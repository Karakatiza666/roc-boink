//! Flexbox layout (port of taffy/src/compute/flexbox.rs, including `flex-wrap: balance`).
//! Step numbers refer to https://www.w3.org/TR/css-flexbox-1/#layout-algorithm.

const std = @import("std");
const geo = @import("../geometry.zig");
const style_mod = @import("../style.zig");
const tree_mod = @import("../tree.zig");
const common = @import("common.zig");
const mm = @import("../math.zig");
const Size = geo.Size;
const Rect = geo.Rect;
const Point = geo.Point;
const Line = geo.Line;
const fmax = geo.fmax;
const fmin = geo.fmin;
const AvailableSpace = style_mod.AvailableSpace;
const Style = style_mod.Style;
const Length = style_mod.Length;
const FlexDirection = style_mod.FlexDirection;
const AlignItems = style_mod.AlignItems;
const AlignContent = style_mod.AlignContent;
const NodeId = tree_mod.NodeId;
const Error = tree_mod.Error;
const Layout = tree_mod.Layout;
const LayoutInput = tree_mod.LayoutInput;
const LayoutOutput = tree_mod.LayoutOutput;
const OofCandidates = tree_mod.OofCandidates;
const AxisStaticEdge = tree_mod.AxisStaticEdge;
const AxisStaticPosition = tree_mod.AxisStaticPosition;
const inf = std.math.inf(f32);

const FlexItem = struct {
    node: NodeId,
    order: u32,
    size: Size(?f32),
    size_style: Size(Length),
    min_size: Size(?f32),
    max_size: Size(?f32),
    aspect_ratio: ?f32,
    align_self: AlignItems,
    overflow: Point(style_mod.Overflow),
    contain: style_mod.Contain,
    scrollbar_width: f32,
    flex_shrink: f32,
    flex_grow: f32,
    flex_basis_is_definite: bool = false,
    resolved_minimum_main_size: f32 = 0,
    relative_inset: Size(f32),
    margin: Rect(f32),
    margin_is_auto: Rect(bool),
    padding: Rect(f32),
    border: Rect(f32),
    box_sizing: style_mod.BoxSizing,
    flex_basis: f32 = 0,
    inner_flex_basis: f32 = 0,
    violation: f32 = 0,
    frozen: bool = false,
    content_flex_fraction: f32 = 0,
    hypothetical_inner_size: Size(f32) = geo.size_zero,
    hypothetical_outer_size: Size(f32) = geo.size_zero,
    target_size: Size(f32) = geo.size_zero,
    outer_target_size: Size(f32) = geo.size_zero,
    baseline: f32 = 0,
    offset_main: f32 = 0,
    offset_cross: f32 = 0,
    oof_candidates: OofCandidates = .{},

    fn boxSizingAdjustment(self: *const FlexItem) Size(f32) {
        return if (self.box_sizing == .content_box) self.padding.add(self.border).sumAxes() else geo.size_zero;
    }
    fn isScrollContainer(self: *const FlexItem) bool {
        return self.overflow.x.isScrollContainer() or self.overflow.y.isScrollContainer();
    }
    fn isStretched(self: *const FlexItem, dir: FlexDirection) bool {
        const cross_size = self.size_style.cross(dir);
        return !self.margin_is_auto.crossStart(dir) and !self.margin_is_auto.crossEnd(dir) and
            (cross_size.isStretch() or (self.align_self.eql(.stretch) and cross_size.isAuto()));
    }
    fn participatesInBaselineAlignment(self: *const FlexItem, dir: FlexDirection) bool {
        return self.align_self.eql(.baseline) and !self.margin_is_auto.crossStart(dir) and !self.margin_is_auto.crossEnd(dir);
    }
};

const FlexLine = struct {
    items: []FlexItem,
    cross_size: f32 = 0,
    offset_cross: f32 = 0,
};

const AlgoConstants = struct {
    dir: FlexDirection,
    layout_direction: style_mod.Direction,
    is_row: bool,
    is_column: bool,
    is_wrap: bool,
    is_wrap_reverse: bool,
    is_balance: bool,
    line_count: ?u16,
    min_size: Size(?f32),
    max_size: Size(?f32),
    border: Rect(f32),
    content_box_inset: Rect(f32),
    padding_box_inset: Rect(f32),
    padding: Rect(f32),
    scrollbar_gutter: Point(f32),
    is_scroll_container: bool,
    gap: Size(f32),
    align_items: AlignItems,
    align_content: AlignContent,
    justify_content: AlignContent,
    node_outer_size: Size(?f32),
    node_inner_size: Size(?f32),
    known_main_size_is_definite: bool,
    has_definite_main_size: bool,
    has_definite_cross_size: bool,
    cross_axis_available_space_is_definite: bool,
    container_size: Size(f32),
    inner_container_size: Size(f32),

    fn dividedCrossSpace(self: *const AlgoConstants, cross_available_space: f32) f32 {
        if (self.line_count) |lc| {
            if (lc > 1) {
                const n: f32 = @floatFromInt(lc);
                return (cross_available_space - (n - 1) * self.gap.cross(self.dir)) / n;
            }
        }
        return cross_available_space;
    }
    fn scrollOriginReversed(self: *const AlgoConstants) Point(bool) {
        const main = self.dir.isReverse();
        const cross = self.is_wrap_reverse;
        const x = if (self.is_column) cross else main;
        const y = if (self.is_column) main else cross;
        return .{ .x = x != self.layout_direction.isRtl(), .y = y };
    }
};

pub fn computeFlexboxLayout(tree: anytype, node: NodeId, inputs: LayoutInput) Error!LayoutOutput {
    const c = common.calcOf(tree);
    const st = tree.getStyle(node);
    const known_dimensions = inputs.known_dimensions;
    const parent_size = inputs.parent_size;
    const contain = st.contain;
    const aspect_ratio = st.aspect_ratio;
    const padding = style_mod.resolveRectOrZero(st.padding, parent_size.width, c);
    const border = style_mod.resolveRectOrZero(st.border, parent_size.width, c);
    const padding_border_sum = padding.sumAxes().add(border.sumAxes());
    const bsa = if (st.box_sizing == .content_box) padding_border_sum else geo.size_zero;
    const min_size = mm.maybeAdd(style_mod.resolveSize(st.min_size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), bsa);
    const max_size = mm.maybeAdd(style_mod.resolveSize(st.max_size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), bsa);
    const clamped_style_size = if (inputs.sizing_mode == .inherent_size)
        mm.maybeClamp(mm.maybeAdd(style_mod.resolveSize(st.size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), bsa), min_size, max_size)
    else
        geo.size_none;
    const min_max_definite_size = @import("../compute.zig").minMaxDefiniteSize(min_size, max_size);
    const styled_based_known_dimensions = known_dimensions.orElse(mm.maybeMax(min_max_definite_size.orElse(clamped_style_size), padding_border_sum));

    if (inputs.run_mode == .compute_size) {
        if (styled_based_known_dimensions.width) |w| if (styled_based_known_dimensions.height) |h|
            return LayoutOutput.fromOuterSize(.{ .width = w, .height = h });
        if (inputs.axis == .horizontal) {
            if (styled_based_known_dimensions.width) |w| return LayoutOutput.fromOuterSize(.{ .width = w, .height = 0 });
        }
    }

    const known_dimensions_are_definite: Size(bool) = .{
        .width = inputs.known_dimensions_are_definite.width or known_dimensions.width == null,
        .height = inputs.known_dimensions_are_definite.height or known_dimensions.height == null,
    };
    var inner = inputs;
    inner.known_dimensions = styled_based_known_dimensions;
    inner.known_dimensions_are_definite = known_dimensions_are_definite;
    var output = try computePreliminary(tree, node, inner);
    if (contain.suppressesBaseline()) output.baselines = .none;
    return output;
}

fn computePreliminary(tree: anytype, node: NodeId, inputs: LayoutInput) Error!LayoutOutput {
    const gpa = tree.allocator();
    const known_dimensions = inputs.known_dimensions;
    const run_mode = inputs.run_mode;
    var constants = computeConstants(tree, tree.getStyle(node), known_dimensions, inputs.known_dimensions_are_definite, inputs.parent_size, inputs.available_space);

    if (tree.childCount(node) == 0) return computeEmptyContainerLayout(tree, inputs, &constants);

    // 9.1.1 Generate flex items
    var flex_items = try generateAnonymousFlexItems(tree, node, &constants);
    defer {
        for (flex_items.items) |*it| it.oof_candidates.deinit(gpa);
        flex_items.deinit(gpa);
    }
    // 9.2.2 Available space
    const available_space = determineAvailableSpace(known_dimensions, inputs.available_space, &constants);
    // 9.2.3 Flex base size and hypothetical main size
    try determineFlexBaseSize(tree, &constants, available_space, flex_items.items);

    // 9.3.5 Collect flex lines
    var flex_lines = if (constants.is_balance)
        try collectBalancedFlexLines(gpa, &constants, available_space, flex_items.items)
    else
        try collectFlexLines(gpa, &constants, available_space, flex_items.items);
    defer flex_lines.deinit(gpa);

    if (constants.node_inner_size.main(constants.dir)) |inner_main_size| {
        const outer_main_size = inner_main_size + constants.content_box_inset.mainAxisSum(constants.dir);
        constants.inner_container_size.setMain(constants.dir, inner_main_size);
        constants.container_size.setMain(constants.dir, outer_main_size);
    } else {
        try determineContainerMainSize(tree, available_space, flex_lines.items, &constants);
        constants.node_inner_size.setMain(constants.dir, constants.inner_container_size.main(constants.dir));
        constants.node_outer_size.setMain(constants.dir, constants.container_size.main(constants.dir));
        // Re-resolve percentage gaps
        const c = common.calcOf(tree);
        const inner_container_size = constants.inner_container_size.main(constants.dir);
        const new_gap = tree.getStyle(node).gap.main(constants.dir).maybeResolve(inner_container_size, c) orelse 0;
        constants.gap.setMain(constants.dir, new_gap);
    }

    if (run_mode == .compute_size and mainAxisIsRequestedAxis(constants.dir, inputs.axis)) {
        return LayoutOutput.fromOuterSize(geo.size_zero.withMain(constants.dir, constants.container_size.main(constants.dir)));
    }

    // 9.3.6 Resolve flexible lengths
    for (flex_lines.items) |*line| resolveFlexibleLengths(line, &constants);
    // 9.4.7 Hypothetical cross sizes
    for (flex_lines.items) |*line| try determineHypotheticalCrossSize(tree, line, &constants, known_dimensions, available_space);
    try calculateChildrenBaseLines(tree, known_dimensions, available_space, flex_lines.items, &constants);
    // 9.4.8 Line cross sizes
    calculateCrossSize(flex_lines.items, known_dimensions, &constants);
    // 9.4.9 align-content: stretch
    handleAlignContentStretch(flex_lines.items, known_dimensions, &constants);
    // 9.4.11 Used cross sizes
    determineUsedCrossSize(tree, flex_lines.items, &constants);
    // 9.5.12 Distribute remaining free space
    distributeRemainingFreeSpace(flex_lines.items, &constants);
    // 9.6.13-14 Cross-axis auto margins and alignment
    resolveCrossAxisAutoMargins(flex_lines.items, &constants);
    // 9.6.15 Container cross size
    const total_line_cross_size = determineContainerCrossSize(flex_lines.items, known_dimensions, &constants);

    if (run_mode == .compute_size) return LayoutOutput.fromOuterSize(constants.container_size);

    // 9.6.16 align-content
    alignFlexLinesPerAlignContent(flex_lines.items, &constants, total_line_cross_size);
    const inflow_overflow_rect = try finalLayoutPass(tree, flex_lines.items, &constants);

    var candidates: OofCandidates = .{};
    errdefer candidates.deinit(gpa);
    try collectOofCandidates(tree, node, &constants, flex_lines.items, &candidates);
    const absolute_position_area = constants.container_size.sub(constants.padding_box_inset.sumAxes());
    const absolute_position_offset: Point(f32) = .{ .x = constants.padding_box_inset.left, .y = constants.padding_box_inset.top };

    const len = tree.childCount(node);
    var order: usize = 0;
    while (order < len) : (order += 1) {
        const child = tree.childId(node, order);
        if (tree.getStyle(child).boxGenerationMode() == .none) {
            tree.setUnroundedLayout(child, &Layout.withOrder(@intCast(order)));
            var o = try common.performChildLayout(tree, child, geo.size_none, geo.size_none, style_mod.available_max_content, .content_size, geo.line_false);
            o.deinit(gpa);
        }
    }

    // 8.5 Container baselines
    var first_vertical_baseline: ?f32 = null;
    if (flex_lines.items.len > 0) {
        const line = if (constants.is_wrap_reverse) flex_lines.items[flex_lines.items.len - 1] else flex_lines.items[0];
        if (line.items.len > 0) {
            if (constants.is_column) {
                const item = if (constants.dir.isReverse()) line.items[line.items.len - 1] else line.items[0];
                first_vertical_baseline = item.baseline;
            } else {
                var found: ?*const FlexItem = null;
                for (line.items) |*it| if (it.participatesInBaselineAlignment(constants.dir)) {
                    found = it;
                    break;
                };
                first_vertical_baseline = (found orelse &line.items[0]).baseline;
            }
        }
    }

    var output = LayoutOutput.fromSizesAndBaselines(
        constants.container_size,
        common.finalizeScrollableOverflow(
            inflow_overflow_rect,
            constants.container_size.sub(constants.border.sumAxes()).sub(.{ .width = constants.scrollbar_gutter.x, .height = constants.scrollbar_gutter.y }),
            constants.scrollOriginReversed(),
            constants.is_scroll_container,
        ),
        .fromFirst(first_vertical_baseline),
    );
    output.oof_candidates = candidates;
    output.oof_positioning_area = .{ .size = absolute_position_area, .offset = absolute_position_offset };
    return output;
}

fn computeEmptyContainerLayout(tree: anytype, inputs: LayoutInput, constants: *AlgoConstants) Error!LayoutOutput {
    const dir = constants.dir;
    const available_space = determineAvailableSpace(inputs.known_dimensions, inputs.available_space, constants);
    if (constants.node_inner_size.main(dir)) |inner_main_size| {
        const outer_main_size = inner_main_size + constants.content_box_inset.mainAxisSum(dir);
        constants.inner_container_size.setMain(dir, inner_main_size);
        constants.container_size.setMain(dir, outer_main_size);
    } else {
        try determineContainerMainSize(tree, available_space, &.{}, constants);
    }
    if (inputs.run_mode == .compute_size and mainAxisIsRequestedAxis(dir, inputs.axis)) {
        return LayoutOutput.fromOuterSize(geo.size_zero.withMain(dir, constants.container_size.main(dir)));
    }
    _ = determineContainerCrossSize(&.{}, inputs.known_dimensions, constants);
    var output = LayoutOutput.fromOuterSize(constants.container_size);
    output.scrollable_overflow_rect = common.finalizeScrollableOverflow(
        .{
            .left = 0,
            .right = if (constants.layout_direction.isRtl()) fmax(constants.container_size.width - constants.border.horizontalAxisSum() - constants.scrollbar_gutter.x, 0) else 0,
            .top = 0,
            .bottom = 0,
        },
        constants.container_size.sub(constants.border.sumAxes()).sub(.{ .width = constants.scrollbar_gutter.x, .height = constants.scrollbar_gutter.y }),
        constants.scrollOriginReversed(),
        constants.is_scroll_container,
    );
    output.oof_positioning_area = .{ .size = geo.size_zero, .offset = geo.point_zero };
    return output;
}

fn mainAxisIsRequestedAxis(dir: FlexDirection, axis: tree_mod.RequestedAxis) bool {
    return switch (axis) {
        .horizontal => dir.isRow(),
        .vertical => dir.isColumn(),
        .both => false,
    };
}

fn resolveNormalAlignment(alignment: AlignItems) AlignItems {
    return if (alignment.keyword == .normal) AlignItems.stretch else alignment;
}

fn computeConstants(tree: anytype, st: *const Style, known_dimensions: Size(?f32), known_dimensions_are_definite: Size(bool), parent_size: Size(?f32), available_space: Size(AvailableSpace)) AlgoConstants {
    const c = common.calcOf(tree);
    const dir = st.flex_direction;
    const is_row = dir.isRow();
    const is_column = dir.isColumn();
    const flex_wrap = st.flex_wrap;
    const is_wrap = flex_wrap.isMultiLine();
    const is_wrap_reverse = flex_wrap.isReverse();
    const is_balance = flex_wrap.isBalance();
    const line_count: ?u16 = if (is_wrap) @max(st.flex_line_count, 1) else null;
    const aspect_ratio = st.aspect_ratio;
    const padding = style_mod.resolveRectOrZero(st.padding, parent_size.width, c);
    const border = style_mod.resolveRectOrZero(st.border, parent_size.width, c);
    const padding_border_sum = padding.sumAxes().add(border.sumAxes());
    const bsa = if (st.box_sizing == .content_box) padding_border_sum else geo.size_zero;
    const align_items = resolveNormalAlignment(st.align_items);
    const align_content = if (st.align_content.keyword == .normal) AlignContent.stretch else st.align_content;
    const justify_content = if (st.justify_content.keyword == .normal) AlignContent.flex_start else st.justify_content;
    const layout_direction = st.direction;
    const scrollbar_gutter: Point(f32) = .{
        .x = if (st.overflow.y == .scroll) st.scrollbar_width else 0,
        .y = if (st.overflow.x == .scroll) st.scrollbar_width else 0,
    };
    const is_scroll_container = st.overflow.x.isScrollContainer() or st.overflow.y.isScrollContainer();
    var content_box_inset = padding.add(border);
    content_box_inset.bottom += scrollbar_gutter.y;
    switch (layout_direction) {
        .ltr => content_box_inset.right += scrollbar_gutter.x,
        .rtl => content_box_inset.left += scrollbar_gutter.x,
    }
    const padding_box_inset = border.add(.{
        .left = if (layout_direction.isRtl()) scrollbar_gutter.x else 0,
        .right = if (layout_direction.isRtl()) 0 else scrollbar_gutter.x,
        .top = 0,
        .bottom = scrollbar_gutter.y,
    });
    const content_padding: Rect(f32) = .{
        .left = content_box_inset.left - border.left - (if (layout_direction.isRtl()) scrollbar_gutter.x else 0),
        .right = content_box_inset.right - border.right - (if (layout_direction.isRtl()) 0 else scrollbar_gutter.x),
        .top = content_box_inset.top - border.top,
        .bottom = content_box_inset.bottom - border.bottom - scrollbar_gutter.y,
    };
    const node_outer_size = known_dimensions;
    const node_inner_size = mm.maybeSub(node_outer_size, content_box_inset.sumAxes());
    const known_main_size_is_definite = known_dimensions_are_definite.main(dir);
    const has_definite_main_size = known_main_size_is_definite and known_dimensions.main(dir) != null;
    const has_definite_cross_size = known_dimensions_are_definite.cross(dir) and known_dimensions.cross(dir) != null;
    const cross_axis_available_space_is_definite = has_definite_cross_size or available_space.cross(dir) == .definite;
    const gap = style_mod.resolveSizeOrZero(st.gap, node_inner_size.orElse(.{ .width = 0, .height = 0 }), c);
    return .{
        .dir = dir,
        .layout_direction = layout_direction,
        .is_row = is_row,
        .is_column = is_column,
        .is_wrap = is_wrap,
        .is_wrap_reverse = is_wrap_reverse,
        .is_balance = is_balance,
        .line_count = line_count,
        .min_size = mm.maybeAdd(style_mod.resolveSize(st.min_size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), bsa),
        .max_size = mm.maybeAdd(style_mod.resolveSize(st.max_size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), bsa),
        .border = border,
        .gap = gap,
        .content_box_inset = content_box_inset,
        .padding_box_inset = padding_box_inset,
        .padding = content_padding,
        .scrollbar_gutter = scrollbar_gutter,
        .is_scroll_container = is_scroll_container,
        .align_items = align_items,
        .align_content = align_content,
        .justify_content = justify_content,
        .node_outer_size = node_outer_size,
        .node_inner_size = node_inner_size,
        .known_main_size_is_definite = known_main_size_is_definite,
        .has_definite_main_size = has_definite_main_size,
        .has_definite_cross_size = has_definite_cross_size,
        .cross_axis_available_space_is_definite = cross_axis_available_space_is_definite,
        .container_size = geo.size_zero,
        .inner_container_size = geo.size_zero,
    };
}

fn resolveRelativeInset(inset: Rect(?f32), constants: *const AlgoConstants) Size(f32) {
    const dir = constants.dir;
    const is_rtl_row = dir.isRow() and constants.layout_direction.isRtl();
    const is_rtl_column = dir.isColumn() and constants.layout_direction.isRtl();
    const neg = struct {
        fn f(v: ?f32) ?f32 {
            return if (v) |x| -x else null;
        }
    }.f;
    const main = if (is_rtl_row)
        inset.mainEnd(dir) orelse neg(inset.mainStart(dir)) orelse 0
    else
        inset.mainStart(dir) orelse neg(inset.mainEnd(dir)) orelse 0;
    const cross = if (is_rtl_column)
        neg(inset.crossEnd(dir)) orelse inset.crossStart(dir) orelse 0
    else
        inset.crossStart(dir) orelse neg(inset.crossEnd(dir)) orelse 0;
    var out = geo.size_zero;
    out.setMain(dir, main);
    out.setCross(dir, cross);
    return out;
}

fn generateAnonymousFlexItems(tree: anytype, node: NodeId, constants: *const AlgoConstants) Error!std.ArrayList(FlexItem) {
    const gpa = tree.allocator();
    const c = common.calcOf(tree);
    const percent_resolution_size = if (constants.known_main_size_is_definite) constants.node_inner_size else constants.node_inner_size.withMain(constants.dir, null);
    var items: std.ArrayList(FlexItem) = .empty;
    errdefer items.deinit(gpa);
    const n = tree.childCount(node);
    var index: usize = 0;
    while (index < n) : (index += 1) {
        const child = tree.childId(node, index);
        const cs: *const Style = tree.getStyle(child);
        if (cs.position.isOutOfFlow()) continue;
        if (cs.boxGenerationMode() == .none) continue;
        if (items.capacity == 0) try items.ensureTotalCapacity(gpa, n);
        const aspect_ratio = cs.aspect_ratio;
        const padding = style_mod.resolveRectOrZero(cs.padding, constants.node_inner_size.width, c);
        const border = style_mod.resolveRectOrZero(cs.border, constants.node_inner_size.width, c);
        const bsa = if (cs.box_sizing == .content_box) padding.add(border).sumAxes() else geo.size_zero;
        items.appendAssumeCapacity(.{
            .node = child,
            .order = @intCast(index),
            .size = mm.maybeAdd(style_mod.resolveSize(cs.size, percent_resolution_size, c).maybeApplyAspectRatio(aspect_ratio), bsa),
            .size_style = cs.size,
            .min_size = mm.maybeAdd(style_mod.resolveSize(cs.min_size, percent_resolution_size, c), bsa),
            .max_size = mm.maybeAdd(style_mod.resolveSize(cs.max_size, percent_resolution_size, c), bsa),
            .aspect_ratio = aspect_ratio,
            .relative_inset = if (cs.position == .relative)
                resolveRelativeInset(style_mod.resolveRectAgainstSize(cs.inset, constants.node_inner_size, c), constants)
            else
                geo.size_zero,
            .margin = style_mod.resolveRectOrZero(cs.margin, constants.node_inner_size.width, c),
            .margin_is_auto = .{ .left = cs.margin.left.isAuto(), .right = cs.margin.right.isAuto(), .top = cs.margin.top.isAuto(), .bottom = cs.margin.bottom.isAuto() },
            .padding = padding,
            .border = border,
            .box_sizing = cs.box_sizing,
            .align_self = resolveNormalAlignment(cs.align_self orelse constants.align_items).resolveSelfRelative(cs.direction, constants.layout_direction, constants.is_column),
            .overflow = cs.overflow,
            .contain = cs.contain,
            .scrollbar_width = cs.scrollbar_width,
            .flex_grow = cs.flex_grow,
            .flex_shrink = cs.flex_shrink,
        });
    }
    return items;
}

fn determineAvailableSpace(known_dimensions: Size(?f32), outer: Size(AvailableSpace), constants: *const AlgoConstants) Size(AvailableSpace) {
    const width: AvailableSpace = if (known_dimensions.width) |w|
        .{ .definite = fmax(w - constants.content_box_inset.horizontalAxisSum(), 0) }
    else
        mm.maybeMax(mm.maybeSub(outer.width, constants.content_box_inset.horizontalAxisSum()), @as(f32, 0));
    const height: AvailableSpace = if (known_dimensions.height) |h|
        .{ .definite = fmax(h - constants.content_box_inset.verticalAxisSum(), 0) }
    else
        mm.maybeMax(mm.maybeSub(outer.height, constants.content_box_inset.verticalAxisSum()), @as(f32, 0));
    return .{ .width = width, .height = height };
}

fn determineFlexBaseSize(tree: anytype, constants: *const AlgoConstants, available_space: Size(AvailableSpace), flex_items: []FlexItem) Error!void {
    const c = common.calcOf(tree);
    const dir = constants.dir;
    for (flex_items) |*child| {
        const cs: *const Style = tree.getStyle(child.node);
        const cross_axis_parent_size = constants.node_inner_size.cross(dir);
        const child_parent_size = geo.size_none.withCross(dir, cross_axis_parent_size);
        const transferred_min_size = child.min_size.maybeApplyAspectRatio(child.aspect_ratio);
        const transferred_max_size = child.max_size.maybeApplyAspectRatio(child.aspect_ratio);
        const child_min_cross = transferred_min_size.cross(dir);
        const child_max_cross = transferred_max_size.cross(dir);

        const cross_axis_available_space: AvailableSpace = switch (available_space.cross(dir)) {
            .definite => |val| .{ .definite = mm.maybeClamp(fmax(constants.dividedCrossSpace(cross_axis_parent_size orelse val) - child.margin.crossAxisSum(dir), 0), child_min_cross, child_max_cross) },
            .min_content => if (child_min_cross) |m| .{ .definite = m } else .min_content,
            .max_content => if (child_max_cross) |m| .{ .definite = m } else .max_content,
        };

        var child_cross_size_is_definite = child.size.cross(dir) != null;
        var child_known_dimensions = child.size.withMain(dir, null);
        child_known_dimensions.setCross(dir, mm.maybeClamp(child_known_dimensions.cross(dir), transferred_min_size.cross(dir), transferred_max_size.cross(dir)));
        if (child.align_self.eql(.stretch) and !child.margin_is_auto.crossStart(dir) and !child.margin_is_auto.crossEnd(dir) and child_known_dimensions.cross(dir) == null) {
            child_known_dimensions.setCross(dir, cross_axis_available_space.intoOption());
            child_cross_size_is_definite = !constants.is_wrap and constants.has_definite_cross_size and cross_axis_parent_size != null;
        }

        const box_sizing_adjustment = child.boxSizingAdjustment().main(dir);
        const percent_resolution_main_size: ?f32 = if (constants.known_main_size_is_definite) constants.node_inner_size.main(dir) else null;
        const flex_basis_style = cs.flex_basis;
        const flex_basis = mm.maybeAdd(flex_basis_style.maybeResolve(percent_resolution_main_size, c), box_sizing_adjustment);

        child.flex_basis = fb: {
            const main_size = child.size.main(dir);
            const main_stretch_size = mm.maybeMax(mm.maybeSub(percent_resolution_main_size, child.margin.mainAxisSum(dir)), @as(f32, 0));
            var keyword_main_available_space: ?AvailableSpace = null;
            if (flex_basis_style.isContent()) {
                keyword_main_available_space = null;
            } else if (flex_basis_style.isSizingKeyword()) {
                if (common.resolveSizingKeyword(flex_basis_style, main_stretch_size, percent_resolution_main_size, c)) |r| switch (r) {
                    .exact => |s| {
                        child.flex_basis_is_definite = true;
                        break :fb s;
                    },
                    .measure => |a| keyword_main_available_space = a,
                };
            } else {
                if (flex_basis orelse (if (flex_basis_style.isAuto()) main_size else null)) |b| {
                    child.flex_basis_is_definite = true;
                    break :fb b;
                }
                if (flex_basis_style.isAuto()) {
                    if (common.resolveSizingKeyword(child.size_style.main(dir), main_stretch_size, percent_resolution_main_size, c)) |r| switch (r) {
                        .exact => |s| {
                            child.flex_basis_is_definite = true;
                            break :fb s;
                        },
                        .measure => |a| keyword_main_available_space = a,
                    };
                }
            }

            if (child_cross_size_is_definite) {
                if (child.aspect_ratio) |ratio| if (child_known_dimensions.cross(dir)) |cross| {
                    child.flex_basis_is_definite = true;
                    break :fb if (dir.isRow()) cross * ratio else cross / ratio;
                };
            }

            const main_avail: AvailableSpace = keyword_main_available_space orelse
                (if (available_space.main(dir) == .min_content) AvailableSpace.min_content else AvailableSpace.max_content);
            const child_available_space = style_mod.available_max_content.withMain(dir, main_avail).withCross(dir, cross_axis_available_space);
            break :fb try common.measureChildSize(tree, child.node, child_known_dimensions, child_parent_size, child_available_space, .content_size, dir.mainAxis(), geo.line_false);
        };

        const padding_border_sum = child.padding.mainAxisSum(dir) + child.border.mainAxisSum(dir);
        child.flex_basis = fmax(child.flex_basis, padding_border_sum);
        child.inner_flex_basis = child.flex_basis - padding_border_sum;
        const pb_axes = child.padding.add(child.border).sumAxes().toOptional();

        const automatic_min: Size(?f32) = .{ .width = child.overflow.x.maybeIntoAutomaticMinSize(), .height = child.overflow.y.maybeIntoAutomaticMinSize() };
        const style_min_main_size = child.min_size.orElse(automatic_min).main(dir);
        child.resolved_minimum_main_size = style_min_main_size orelse blk: {
            const child_available_space = style_mod.available_min_content.withCross(dir, cross_axis_available_space);
            const min_content_main_size = try common.measureChildSize(tree, child.node, child_known_dimensions, child_parent_size, child_available_space, .content_size, dir.mainAxis(), geo.line_false);
            const clamped = mm.maybeMin(mm.maybeMin(min_content_main_size, child.size.main(dir)), transferred_max_size.main(dir));
            break :blk mm.maybeMax(clamped, pb_axes.main(dir));
        };

        const hypothetical_inner_min_main = mm.maybeMax(mm.maybeMax(child.resolved_minimum_main_size, transferred_min_size.main(dir)), pb_axes.main(dir));
        const hypothetical_inner_size = mm.maybeClamp(child.flex_basis, @as(?f32, hypothetical_inner_min_main), transferred_max_size.main(dir));
        const hypothetical_outer_size = hypothetical_inner_size + child.margin.mainAxisSum(dir);
        child.hypothetical_inner_size.setMain(dir, hypothetical_inner_size);
        child.hypothetical_outer_size.setMain(dir, hypothetical_outer_size);
    }
}

fn singleLine(gpa: std.mem.Allocator, items: []FlexItem) Error!std.ArrayList(FlexLine) {
    var lines: std.ArrayList(FlexLine) = .empty;
    try lines.append(gpa, .{ .items = items });
    return lines;
}

fn linePerItem(gpa: std.mem.Allocator, items: []FlexItem) Error!std.ArrayList(FlexLine) {
    var lines: std.ArrayList(FlexLine) = .empty;
    errdefer lines.deinit(gpa);
    try lines.ensureTotalCapacity(gpa, items.len);
    for (0..items.len) |i| lines.appendAssumeCapacity(.{ .items = items[i .. i + 1] });
    return lines;
}

fn wrapMainAvailableSpace(constants: *const AlgoConstants, available_space: Size(AvailableSpace)) AvailableSpace {
    if (constants.max_size.main(constants.dir)) |max_size| {
        var available = available_space.main(constants.dir).intoOption() orelse max_size;
        if (!constants.has_definite_main_size) available = fmin(available, max_size);
        return .{ .definite = mm.maybeMax(available, constants.min_size.main(constants.dir)) };
    }
    if (!constants.dir.isRow() and !constants.has_definite_main_size and available_space.main(constants.dir).isDefinite()) return .max_content;
    return available_space.main(constants.dir);
}

fn collectFlexLines(gpa: std.mem.Allocator, constants: *const AlgoConstants, available_space: Size(AvailableSpace), flex_items: []FlexItem) Error!std.ArrayList(FlexLine) {
    if (!constants.is_wrap or !constants.known_main_size_is_definite) return singleLine(gpa, flex_items);
    switch (wrapMainAvailableSpace(constants, available_space)) {
        .max_content => return singleLine(gpa, flex_items),
        .min_content => return linePerItem(gpa, flex_items),
        .definite => |main_axis_available_space| {
            var lines: std.ArrayList(FlexLine) = .empty;
            errdefer lines.deinit(gpa);
            var rest = flex_items;
            const main_axis_gap = constants.gap.main(constants.dir);
            while (rest.len > 0) {
                var line_length: f32 = 0;
                var index: usize = rest.len;
                for (rest, 0..) |*child, idx| {
                    const gap_contribution: f32 = if (idx == 0) 0 else main_axis_gap;
                    line_length += child.hypothetical_outer_size.main(constants.dir) + gap_contribution;
                    if (line_length > main_axis_available_space and idx != 0) {
                        index = idx;
                        break;
                    }
                }
                try lines.append(gpa, .{ .items = rest[0..index] });
                rest = rest[index..];
            }
            return lines;
        },
    }
}

fn collectBalancedFlexLines(gpa: std.mem.Allocator, constants: *const AlgoConstants, available_space: Size(AvailableSpace), flex_items: []FlexItem) Error!std.ArrayList(FlexLine) {
    if (flex_items.len == 0) return .empty;
    const main_axis_available_space: AvailableSpace = if (constants.known_main_size_is_definite) wrapMainAvailableSpace(constants, available_space) else .max_content;
    if (main_axis_available_space == .min_content) return linePerItem(gpa, flex_items);
    const line_break_size = main_axis_available_space.intoOption() orelse inf;
    const min_line_count: usize = constants.line_count orelse 1;
    const sizes = try gpa.alloc(f32, flex_items.len);
    defer gpa.free(sizes);
    for (flex_items, sizes) |*it, *s| s.* = it.hypothetical_outer_size.main(constants.dir);
    const counts = try balance.balancedLineItemCounts(gpa, sizes, line_break_size, constants.gap.main(constants.dir), min_line_count);
    defer gpa.free(counts);
    var lines: std.ArrayList(FlexLine) = .empty;
    errdefer lines.deinit(gpa);
    try lines.ensureTotalCapacity(gpa, counts.len);
    var rest = flex_items;
    for (counts) |count| {
        lines.appendAssumeCapacity(.{ .items = rest[0..count] });
        rest = rest[count..];
    }
    std.debug.assert(rest.len == 0);
    return lines;
}

fn itemKnownDimensionDefiniteness(constants: *const AlgoConstants, item: *const FlexItem) Size(bool) {
    const dir = constants.dir;
    const main_is_definite = constants.has_definite_main_size or item.flex_basis_is_definite;
    const has_cross_auto_margins = item.margin_is_auto.crossStart(dir) or item.margin_is_auto.crossEnd(dir);
    const cross_size = item.size_style.cross(dir);
    const is_stretched = !has_cross_auto_margins and (cross_size.isStretch() or (item.align_self.eql(.stretch) and cross_size.isAuto()));
    const cross_is_definite = is_stretched or item.size.cross(dir) != null or (!dir.isRow() and constants.cross_axis_available_space_is_definite);
    const base: Size(bool) = .{ .width = true, .height = true };
    return base.withMain(dir, main_is_definite).withCross(dir, cross_is_definite);
}

fn sumAxisGaps(gap: f32, num_items: usize) f32 {
    if (num_items <= 1) return 0;
    return gap * @as(f32, @floatFromInt(num_items - 1));
}

fn itemMainLength(child: *const FlexItem, dir: FlexDirection) f32 {
    const padding_border_sum = child.padding.add(child.border).mainAxisSum(dir);
    return fmax(mm.maybeMax(child.flex_basis, child.min_size.main(dir)) + child.margin.mainAxisSum(dir), padding_border_sum);
}

fn determineContainerMainSize(tree: anytype, available_space: Size(AvailableSpace), lines: []FlexLine, constants: *AlgoConstants) Error!void {
    const gpa = tree.allocator();
    const dir = constants.dir;
    const main_content_box_inset = constants.content_box_inset.mainAxisSum(dir);
    const outer_main_size: f32 = constants.node_outer_size.main(dir) orelse switch (available_space.main(dir)) {
        .definite => |main_axis_available_space| blk: {
            const main_axis_gap = constants.gap.main(dir);
            var longest_line_length: f32 = 0;
            var any = false;
            for (lines) |line| {
                var total: f32 = 0;
                for (line.items) |*child| total += itemMainLength(child, dir);
                const len = total + sumAxisGaps(main_axis_gap, line.items.len);
                if (!any or len > longest_line_length) longest_line_length = len;
                any = true;
            }
            const size = longest_line_length + main_content_box_inset;
            if (constants.is_balance) {
                const min_line_count: usize = constants.line_count orelse 1;
                var item_count: usize = 0;
                for (lines) |line| item_count += line.items.len;
                if (item_count == 0) break :blk size;
                const item_lengths = try gpa.alloc(f32, item_count);
                defer gpa.free(item_lengths);
                var k: usize = 0;
                for (lines) |line| for (line.items) |*child| {
                    item_lengths[k] = itemMainLength(child, dir);
                    k += 1;
                };
                const counts = try balance.balancedLineItemCounts(gpa, item_lengths, inf, main_axis_gap, @max(min_line_count, 1));
                defer gpa.free(counts);
                var widest: f32 = 0;
                var index: usize = 0;
                for (counts) |count| {
                    var l: f32 = 0;
                    for (item_lengths[index .. index + count]) |v| l += v;
                    l += sumAxisGaps(main_axis_gap, count);
                    widest = fmax(widest, l);
                    index += count;
                }
                const max_content_size = widest + main_content_box_inset;
                break :blk fmax(size, fmin(max_content_size, main_axis_available_space));
            }
            break :blk if (lines.len > 1) fmax(size, main_axis_available_space) else size;
        },
        .min_content, .max_content => blk: {
            if (available_space.main(dir) == .min_content and constants.is_wrap) {
                var longest_line_length: f32 = 0;
                var any = false;
                for (lines) |line| {
                    var total: f32 = 0;
                    for (line.items) |*child| total += itemMainLength(child, dir);
                    const len = total + sumAxisGaps(constants.gap.main(dir), line.items.len);
                    if (!any or len > longest_line_length) longest_line_length = len;
                    any = true;
                }
                break :blk longest_line_length + main_content_box_inset;
            }
            var main_size: f32 = 0;
            for (lines) |line| {
                for (line.items) |*item| {
                    const style_min = item.min_size.main(dir);
                    const margin_sum = item.margin.mainAxisSum(dir);
                    const style_preferred = item.size.main(dir);
                    const style_max = item.max_size.main(dir);
                    const clamping_basis: ?f32 = if (constants.is_row) mm.maybeMax(@as(?f32, item.flex_basis), style_preferred) else item.flex_basis;
                    const flex_basis_min: ?f32 = if (item.flex_shrink == 0) clamping_basis else null;
                    const flex_basis_max: ?f32 = if (item.flex_grow == 0) clamping_basis else null;
                    const min_main_size = fmax(mm.maybeMax(style_min, flex_basis_min) orelse flex_basis_min orelse item.resolved_minimum_main_size, item.resolved_minimum_main_size);
                    const max_main_size = mm.maybeMin(style_max, flex_basis_max) orelse flex_basis_max orelse inf;

                    const content_contribution: f32 = cc: {
                        if (style_preferred) |pref| {
                            if (max_main_size <= min_main_size or max_main_size <= pref) break :cc fmax(fmin(pref, max_main_size), min_main_size) + margin_sum;
                        }
                        if (max_main_size <= min_main_size) break :cc min_main_size + margin_sum;
                        if (item.isScrollContainer()) break :cc item.flex_basis + margin_sum;
                        if (style_preferred) |pref| {
                            const item_pb_main = item.padding.mainAxisSum(dir) + item.border.mainAxisSum(dir);
                            const inner_main_size = fmax(pref, item_pb_main);
                            if (constants.is_row) break :cc mm.maybeClamp(inner_main_size + margin_sum, style_min, style_max);
                            break :cc mm.maybeClamp(fmax(inner_main_size, item.flex_basis) + margin_sum, style_min, style_max);
                        }
                        const cross_axis_parent_size = constants.node_inner_size.cross(dir);
                        const child_min_cross = item.min_size.cross(dir);
                        const child_max_cross = item.max_size.cross(dir);
                        const ac = available_space.cross(dir);
                        const mapped: AvailableSpace = switch (ac) {
                            .definite => |val| .{ .definite = fmax(constants.dividedCrossSpace(cross_axis_parent_size orelse val) - item.margin.crossAxisSum(dir), 0) },
                            else => ac,
                        };
                        const cross_axis_available_space = mm.maybeClamp(mapped, child_min_cross, child_max_cross);
                        const child_available_space = available_space.withCross(dir, cross_axis_available_space);
                        var ckd = item.size.withMain(dir, null);
                        const tmin = item.min_size.maybeApplyAspectRatio(item.aspect_ratio);
                        const tmax = item.max_size.maybeApplyAspectRatio(item.aspect_ratio);
                        ckd.setCross(dir, mm.maybeClamp(ckd.cross(dir), tmin.cross(dir), tmax.cross(dir)));
                        if (item.align_self.eql(.stretch) and ckd.cross(dir) == null) ckd.setCross(dir, cross_axis_available_space.intoOption());
                        const measured_main_size = try common.measureChildSize(tree, item.node, ckd, constants.node_inner_size, child_available_space, .content_size, dir.mainAxis(), geo.line_false);
                        const transferred_main_size: ?f32 = if (item.aspect_ratio) |ratio| (if (ckd.cross(dir)) |cr| (if (constants.is_row) cr * ratio else cr / ratio) else null) else null;
                        const inner_main_size = mm.maybeMax(measured_main_size, transferred_main_size);
                        if (constants.is_row) break :cc mm.maybeClamp(inner_main_size + margin_sum, style_min, style_max);
                        break :cc mm.maybeClamp(fmax(inner_main_size, item.flex_basis) + margin_sum, style_min, style_max);
                    };
                    item.content_flex_fraction = cf: {
                        const diff = content_contribution - margin_sum - item.flex_basis;
                        if (diff > 0) break :cf diff / fmax(1, item.flex_grow);
                        if (diff < 0) break :cf diff / (fmax(1, item.flex_shrink) * item.inner_flex_basis);
                        break :cf 0;
                    };
                }
                const floor_by_largest_item = constants.is_wrap and constants.is_row;
                var largest_item_size: f32 = 0;
                var item_main_size_sum: f32 = 0;
                for (line.items) |*item| {
                    const flex_fraction = item.content_flex_fraction;
                    const flex_contribution: f32 = if (item.content_flex_fraction > 0)
                        fmax(1, item.flex_grow) * flex_fraction
                    else if (item.content_flex_fraction < 0) fc: {
                        const scaled = fmax(1, item.flex_shrink) * item.inner_flex_basis;
                        break :fc if (scaled == 0) 0 else scaled * flex_fraction;
                    } else 0;
                    const size = item.flex_basis + flex_contribution + item.margin.mainAxisSum(dir);
                    if (floor_by_largest_item) largest_item_size = fmax(largest_item_size, size);
                    item_main_size_sum += size;
                }
                const gap_sum = sumAxisGaps(constants.gap.main(dir), line.items.len);
                main_size = fmax(main_size, fmax(largest_item_size, item_main_size_sum + gap_sum));
            }
            break :blk main_size + main_content_box_inset;
        },
    };
    const clamped = fmax(mm.maybeClamp(outer_main_size, constants.min_size.main(dir), constants.max_size.main(dir)), main_content_box_inset - constants.scrollbar_gutter.main(dir));
    const inner_main_size = fmax(clamped - main_content_box_inset, 0);
    constants.container_size.setMain(dir, clamped);
    constants.inner_container_size.setMain(dir, inner_main_size);
    constants.node_inner_size.setMain(dir, inner_main_size);
}

fn resolveFlexibleLengths(line: *FlexLine, constants: *const AlgoConstants) void {
    const dir = constants.dir;
    const total_main_axis_gap = sumAxisGaps(constants.gap.main(dir), line.items.len);
    var total_hypothetical_outer_main_size: f32 = 0;
    for (line.items) |*child| total_hypothetical_outer_main_size += child.hypothetical_outer_size.main(dir);
    const used_flex_factor = total_main_axis_gap + total_hypothetical_outer_main_size;
    const inner_main = constants.node_inner_size.main(dir) orelse 0;
    const growing = used_flex_factor < inner_main;
    const shrinking = used_flex_factor > inner_main;
    const exactly_sized = !growing and !shrinking;

    for (line.items) |*child| {
        const inner_target_size = child.hypothetical_inner_size.main(dir);
        child.target_size.setMain(dir, inner_target_size);
        if (exactly_sized or (child.flex_grow == 0 and child.flex_shrink == 0) or
            (growing and child.flex_basis > child.hypothetical_inner_size.main(dir)) or
            (shrinking and child.flex_basis < child.hypothetical_inner_size.main(dir)))
        {
            child.frozen = true;
            child.outer_target_size.setMain(dir, inner_target_size + child.margin.mainAxisSum(dir));
        }
    }
    if (exactly_sized) return;

    var used_space: f32 = total_main_axis_gap;
    for (line.items) |*child| {
        used_space += if (child.frozen) child.outer_target_size.main(dir) else child.flex_basis + child.margin.mainAxisSum(dir);
    }
    const initial_free_space = mm.maybeSub(constants.node_inner_size.main(dir), used_space) orelse 0;

    while (true) {
        var all_frozen = true;
        var items_space: f32 = 0;
        var sum_flex_grow: f32 = 0;
        var sum_flex_shrink: f32 = 0;
        for (line.items) |*child| {
            if (child.frozen) {
                items_space += child.outer_target_size.main(dir);
            } else {
                all_frozen = false;
                items_space += child.flex_basis + child.margin.mainAxisSum(dir);
                sum_flex_grow += child.flex_grow;
                sum_flex_shrink += child.flex_shrink;
            }
        }
        if (all_frozen) break;
        const used = total_main_axis_gap + items_space;
        const free_space: f32 = if (growing and sum_flex_grow < 1)
            mm.maybeMin(initial_free_space * sum_flex_grow - total_main_axis_gap, mm.maybeSub(constants.node_inner_size.main(dir), used))
        else if (shrinking and sum_flex_shrink < 1)
            mm.maybeMax(initial_free_space * sum_flex_shrink - total_main_axis_gap, mm.maybeSub(constants.node_inner_size.main(dir), used))
        else
            mm.maybeSub(constants.node_inner_size.main(dir), used) orelse (used_flex_factor - used);

        if (std.math.isNormal(free_space)) {
            if (growing and sum_flex_grow > 0) {
                for (line.items) |*child| if (!child.frozen) {
                    child.target_size.setMain(dir, child.flex_basis + free_space * (child.flex_grow / sum_flex_grow));
                };
            } else if (shrinking and sum_flex_shrink > 0) {
                var sum_scaled: f32 = 0;
                for (line.items) |*child| if (!child.frozen) {
                    sum_scaled += child.inner_flex_basis * child.flex_shrink;
                };
                if (sum_scaled > 0) {
                    for (line.items) |*child| if (!child.frozen) {
                        const scaled = child.inner_flex_basis * child.flex_shrink;
                        child.target_size.setMain(dir, child.flex_basis + free_space * (scaled / sum_scaled));
                    };
                }
            }
        }

        var total_violation: f32 = 0;
        for (line.items) |*child| if (!child.frozen) {
            const resolved_min_main: ?f32 = child.resolved_minimum_main_size;
            const max_main = child.max_size.main(dir);
            const clamped = fmax(mm.maybeClamp(child.target_size.main(dir), resolved_min_main, max_main), 0);
            child.violation = clamped - child.target_size.main(dir);
            child.target_size.setMain(dir, clamped);
            child.outer_target_size.setMain(dir, child.target_size.main(dir) + child.margin.mainAxisSum(dir));
            total_violation += child.violation;
        };
        for (line.items) |*child| if (!child.frozen) {
            if (total_violation > 0) {
                child.frozen = child.violation > 0;
            } else if (total_violation < 0) {
                child.frozen = child.violation < 0;
            } else {
                child.frozen = true;
            }
        };
    }
}

fn determineHypotheticalCrossSize(tree: anytype, line: *FlexLine, constants: *const AlgoConstants, node_size: Size(?f32), available_space: Size(AvailableSpace)) Error!void {
    const c = common.calcOf(tree);
    const gpa = tree.allocator();
    const dir = constants.dir;
    const line_cross_size_is_known = !constants.is_wrap and node_size.cross(dir) != null;
    for (line.items) |*child| {
        const padding_border_sum = child.padding.add(child.border).crossAxisSum(dir);
        if (line_cross_size_is_known and child.isStretched(dir) and !child.participatesInBaselineAlignment(dir)) continue;
        const child_available_main: AvailableSpace = .{ .definite = fmax(constants.container_size.main(dir) - child.margin.mainAxisSum(dir), 0) };
        const transferred_min_cross = child.min_size.maybeApplyAspectRatio(child.aspect_ratio).cross(dir);
        const transferred_max_cross = child.max_size.maybeApplyAspectRatio(child.aspect_ratio).cross(dir);
        const child_cross = mm.maybeMax(mm.maybeClamp(child.size.cross(dir), transferred_min_cross, transferred_max_cross), padding_border_sum);
        const ac = available_space.cross(dir);
        const mapped: AvailableSpace = switch (ac) {
            .definite => |val| .{ .definite = fmax(constants.dividedCrossSpace(val) - child.margin.crossAxisSum(dir), 0) },
            else => ac,
        };
        var child_available_cross = mm.maybeMax(mm.maybeClamp(mapped, transferred_min_cross, transferred_max_cross), padding_border_sum);
        const cross_stretch_size: ?f32 = mm.maybeMax(mm.maybeSub(if (constants.node_inner_size.cross(dir)) |v| constants.dividedCrossSpace(v) else null, child.margin.crossAxisSum(dir)), @as(f32, 0));
        if (common.resolveSizingKeyword(child.size_style.cross(dir), cross_stretch_size, constants.node_inner_size.cross(dir), c)) |r| {
            if (r == .measure) child_available_cross = r.measure;
        }
        const child_inner_cross = child_cross orelse blk: {
            var out = try tree.computeChildLayout(child.node, .{
                .run_mode = .compute_size,
                .sizing_mode = .content_size,
                .axis = .fromAbs(dir.crossAxis()),
                .known_dimensions = .{
                    .width = if (constants.is_row) child.target_size.width else child_cross,
                    .height = if (constants.is_row) child_cross else child.target_size.height,
                },
                .known_dimensions_are_definite = itemKnownDimensionDefiniteness(constants, child),
                .parent_size = constants.node_inner_size,
                .available_space = .{
                    .width = if (constants.is_row) child_available_main else child_available_cross,
                    .height = if (constants.is_row) child_available_cross else child_available_main,
                },
            });
            out.deinit(gpa);
            break :blk fmax(mm.maybeClamp(out.size.getAbs(dir.crossAxis()), transferred_min_cross, transferred_max_cross), padding_border_sum);
        };
        child.hypothetical_inner_size.setCross(dir, child_inner_cross);
        child.hypothetical_outer_size.setCross(dir, child_inner_cross + child.margin.crossAxisSum(dir));
    }
}

fn calculateChildrenBaseLines(tree: anytype, node_size: Size(?f32), available_space: Size(AvailableSpace), flex_lines: []FlexLine, constants: *const AlgoConstants) Error!void {
    const gpa = tree.allocator();
    if (!constants.is_row) return;
    const dir = constants.dir;
    for (flex_lines) |*line| {
        var count: usize = 0;
        for (line.items) |*child| {
            if (child.participatesInBaselineAlignment(dir)) count += 1;
        }
        if (count <= 1) continue;
        for (line.items) |*child| {
            if (!child.participatesInBaselineAlignment(dir)) continue;
            const avail: Size(AvailableSpace) = .{
                .width = if (constants.is_row) .{ .definite = constants.container_size.width } else available_space.width.maybeSet(node_size.width),
                .height = if (constants.is_row) available_space.height.maybeSet(node_size.height) else .{ .definite = constants.container_size.height },
            };
            var out = try tree.computeChildLayout(child.node, .{
                .run_mode = .perform_layout,
                .sizing_mode = .content_size,
                .axis = .both,
                .known_dimensions = .{
                    .width = if (constants.is_row) child.target_size.width else child.hypothetical_inner_size.width,
                    .height = if (constants.is_row) child.hypothetical_inner_size.height else child.target_size.height,
                },
                .known_dimensions_are_definite = itemKnownDimensionDefiniteness(constants, child),
                .parent_size = constants.node_inner_size,
                .available_space = mm.maybeMax(mm.maybeSub(avail, child.margin.sumAxes()), geo.size_zero),
            });
            defer out.deinit(gpa);
            const height = out.size.height;
            const baseline = common.childFirstBaseline(out.baselines.first, height, child.overflow.y) orelse height;
            child.baseline = baseline + child.margin.top;
        }
    }
}

fn calculateCrossSize(flex_lines: []FlexLine, node_size: Size(?f32), constants: *const AlgoConstants) void {
    const dir = constants.dir;
    if (!constants.is_wrap and node_size.cross(dir) != null) {
        const cross_axis_padding_border = constants.content_box_inset.crossAxisSum(dir);
        flex_lines[0].cross_size = mm.maybeMax(mm.maybeSub(mm.maybeClamp(node_size.cross(dir), constants.min_size.cross(dir), constants.max_size.cross(dir)), cross_axis_padding_border), @as(f32, 0)) orelse 0;
        return;
    }
    for (flex_lines) |*line| {
        var max_baseline: f32 = 0;
        for (line.items) |*child| max_baseline = fmax(max_baseline, child.baseline);
        var cross: f32 = 0;
        for (line.items) |*child| {
            const v = if (child.participatesInBaselineAlignment(dir))
                max_baseline - child.baseline + child.hypothetical_outer_size.cross(dir)
            else
                child.hypothetical_outer_size.cross(dir);
            cross = fmax(cross, v);
        }
        line.cross_size = cross;
    }
    if (!constants.is_wrap) {
        const cross_axis_padding_border = constants.content_box_inset.crossAxisSum(dir);
        flex_lines[0].cross_size = mm.maybeClamp(
            flex_lines[0].cross_size,
            mm.maybeSub(constants.min_size.cross(dir), cross_axis_padding_border),
            mm.maybeSub(constants.max_size.cross(dir), cross_axis_padding_border),
        );
    }
}

fn handleAlignContentStretch(flex_lines: []FlexLine, node_size: Size(?f32), constants: *const AlgoConstants) void {
    if (!constants.align_content.eql(.stretch)) return;
    const dir = constants.dir;
    const cross_axis_padding_border = constants.content_box_inset.crossAxisSum(dir);
    const cross_min_size = constants.min_size.cross(dir);
    const cross_max_size = constants.max_size.cross(dir);
    const container_min_inner_cross = mm.maybeMax(mm.maybeSub(mm.maybeClamp(node_size.cross(dir) orelse cross_min_size, cross_min_size, cross_max_size), cross_axis_padding_border), @as(f32, 0)) orelse 0;
    const total_cross_axis_gap = sumAxisGaps(constants.gap.cross(dir), flex_lines.len);
    var lines_total_cross: f32 = total_cross_axis_gap;
    for (flex_lines) |line| lines_total_cross += line.cross_size;
    if (lines_total_cross < container_min_inner_cross) {
        const remaining = container_min_inner_cross - lines_total_cross;
        const addition = remaining / @as(f32, @floatFromInt(flex_lines.len));
        for (flex_lines) |*line| line.cross_size += addition;
    }
}

fn determineUsedCrossSize(tree: anytype, flex_lines: []FlexLine, constants: *const AlgoConstants) void {
    const c = common.calcOf(tree);
    const dir = constants.dir;
    for (flex_lines) |*line| {
        const line_cross_size = line.cross_size;
        for (line.items) |*child| {
            const cs: *const Style = tree.getStyle(child.node);
            if (child.isStretched(dir)) {
                const max_size_ignoring_aspect_ratio = mm.maybeAdd(style_mod.resolveSize(cs.max_size, constants.node_inner_size, c), child.boxSizingAdjustment());
                child.target_size.setCross(dir, mm.maybeClamp(fmax(line_cross_size - child.margin.crossAxisSum(dir), 0), child.min_size.cross(dir), max_size_ignoring_aspect_ratio.cross(dir)));
            } else {
                child.target_size.setCross(dir, child.hypothetical_inner_size.cross(dir));
            }
            child.outer_target_size.setCross(dir, child.target_size.cross(dir) + child.margin.crossAxisSum(dir));
        }
    }
}

fn distributeRemainingFreeSpace(flex_lines: []FlexLine, constants: *const AlgoConstants) void {
    const dir = constants.dir;
    for (flex_lines) |*line| {
        const total_main_axis_gap = sumAxisGaps(constants.gap.main(dir), line.items.len);
        var used_space: f32 = total_main_axis_gap;
        for (line.items) |*child| used_space += child.outer_target_size.main(dir);
        var free_space = constants.inner_container_size.main(dir) - used_space;
        var num_auto_margins: usize = 0;
        for (line.items) |*child| {
            if (child.margin_is_auto.mainStart(dir)) num_auto_margins += 1;
            if (child.margin_is_auto.mainEnd(dir)) num_auto_margins += 1;
        }
        if (free_space > 0 and num_auto_margins > 0) {
            const margin = free_space / @as(f32, @floatFromInt(num_auto_margins));
            for (line.items) |*child| {
                if (child.margin_is_auto.mainStart(dir)) {
                    if (constants.is_row) child.margin.left = margin else child.margin.top = margin;
                }
                if (child.margin_is_auto.mainEnd(dir)) {
                    if (constants.is_row) child.margin.right = margin else child.margin.bottom = margin;
                }
            }
            free_space = 0;
        }
        const num_items = line.items.len;
        const layout_reverse = dir.isReverse();
        const gap = constants.gap.main(dir);
        const mode = common.applyAlignmentFallback(free_space, num_items, constants.justify_content);
        for (0..num_items) |i| {
            const child = if (layout_reverse) &line.items[num_items - 1 - i] else &line.items[i];
            child.offset_main = common.computeAlignmentOffset(free_space, num_items, gap, mode, layout_reverse, i == 0);
        }
    }
}

fn resolveCrossAxisAutoMargins(flex_lines: []FlexLine, constants: *const AlgoConstants) void {
    const dir = constants.dir;
    for (flex_lines) |*line| {
        const line_cross_size = line.cross_size;
        var max_baseline: f32 = 0;
        for (line.items) |*child| max_baseline = fmax(max_baseline, child.baseline);
        var max_baseline_to_bottom: f32 = 0;
        for (line.items) |*child| {
            if (child.participatesInBaselineAlignment(dir)) max_baseline_to_bottom = fmax(max_baseline_to_bottom, child.outer_target_size.cross(dir) - child.baseline);
        }
        for (line.items) |*child| {
            const free_space = line_cross_size - child.outer_target_size.cross(dir);
            const start_auto = child.margin_is_auto.crossStart(dir);
            const end_auto = child.margin_is_auto.crossEnd(dir);
            if (start_auto and end_auto) {
                if (constants.is_row) {
                    child.margin.top = free_space / 2;
                    child.margin.bottom = free_space / 2;
                } else {
                    child.margin.left = free_space / 2;
                    child.margin.right = free_space / 2;
                }
            } else if (start_auto) {
                if (constants.is_row) child.margin.top = free_space else child.margin.left = free_space;
            } else if (end_auto) {
                if (constants.is_row) child.margin.bottom = free_space else child.margin.right = free_space;
            } else {
                child.offset_cross = alignFlexItemsAlongCrossAxis(child, free_space, max_baseline, max_baseline_to_bottom, constants);
            }
        }
    }
}

fn alignFlexItemsAlongCrossAxis(child: *const FlexItem, free_space: f32, max_baseline: f32, max_baseline_to_bottom_distance: f32, constants: *const AlgoConstants) f32 {
    const cross_axis_should_reverse = constants.is_column and constants.layout_direction == .rtl;
    const kw: style_mod.AlignItemsKeyword = if (child.align_self.isSafe() and free_space < 0) .start else child.align_self.keyword;
    return switch (kw) {
        .start => if (cross_axis_should_reverse) free_space else 0,
        .flex_start => if (constants.is_wrap_reverse != cross_axis_should_reverse) free_space else 0,
        .end => if (cross_axis_should_reverse) 0 else free_space,
        .flex_end => if (constants.is_wrap_reverse != cross_axis_should_reverse) 0 else free_space,
        .center => free_space / 2,
        .baseline => if (constants.is_row) blk: {
            if (constants.is_wrap_reverse) {
                const line_cross_size = free_space + child.outer_target_size.cross(constants.dir);
                break :blk line_cross_size - max_baseline_to_bottom_distance - child.baseline;
            }
            break :blk max_baseline - child.baseline;
        } else blk: {
            const baseline_column_should_reverse = cross_axis_should_reverse and !constants.is_wrap;
            break :blk if (constants.is_wrap_reverse != baseline_column_should_reverse) free_space else 0;
        },
        .stretch => if (constants.is_wrap_reverse != cross_axis_should_reverse) free_space else 0,
        .normal, .self_start, .self_end => unreachable,
    };
}

fn determineContainerCrossSize(flex_lines: []const FlexLine, node_size: Size(?f32), constants: *AlgoConstants) f32 {
    const dir = constants.dir;
    const total_cross_axis_gap = sumAxisGaps(constants.gap.cross(dir), flex_lines.len);
    var total_line_cross_size: f32 = 0;
    for (flex_lines) |line| total_line_cross_size += line.cross_size;
    const padding_border_sum = constants.content_box_inset.crossAxisSum(dir);
    const cross_scrollbar_gutter = constants.scrollbar_gutter.cross(dir);
    const outer_container_size = fmax(
        mm.maybeClamp(node_size.cross(dir) orelse (total_line_cross_size + total_cross_axis_gap + padding_border_sum), constants.min_size.cross(dir), constants.max_size.cross(dir)),
        padding_border_sum - cross_scrollbar_gutter,
    );
    const inner_container_size = fmax(outer_container_size - padding_border_sum, 0);
    constants.container_size.setCross(dir, outer_container_size);
    constants.inner_container_size.setCross(dir, inner_container_size);
    return total_line_cross_size;
}

fn alignFlexLinesPerAlignContent(flex_lines: []FlexLine, constants: *const AlgoConstants, total_cross_size: f32) void {
    const num_lines = flex_lines.len;
    const gap = constants.gap.cross(constants.dir);
    const total_cross_axis_gap = sumAxisGaps(gap, num_lines);
    const free_space = constants.inner_container_size.cross(constants.dir) - total_cross_size - total_cross_axis_gap;
    const mode = common.applyAlignmentFallback(free_space, num_lines, constants.align_content);
    for (0..num_lines) |i| {
        const line = if (constants.is_wrap_reverse) &flex_lines[num_lines - 1 - i] else &flex_lines[i];
        line.offset_cross = common.computeAlignmentOffset(free_space, num_lines, gap, mode, constants.is_wrap_reverse, i == 0);
    }
}

fn calculateFlexItem(
    tree: anytype,
    item: *FlexItem,
    total_offset_main: *f32,
    total_offset_cross: f32,
    line_offset_cross: f32,
    total_overflow_rect: *Rect(f32),
    overflow_container: *const common.ScrollableOverflowContainer,
    constants: *const AlgoConstants,
) Error!void {
    const gpa = tree.allocator();
    const container_size = constants.container_size;
    const direction = constants.dir;
    const layout_direction = constants.layout_direction;
    const avail = container_size.sub(item.margin.sumAxes());
    var layout_output = try tree.computeChildLayout(item.node, .{
        .run_mode = .perform_layout,
        .sizing_mode = .content_size,
        .axis = .both,
        .known_dimensions = item.target_size.toOptional(),
        .known_dimensions_are_definite = itemKnownDimensionDefiniteness(constants, item),
        .parent_size = constants.node_inner_size,
        .available_space = .{ .width = .{ .definite = fmax(avail.width, 0) }, .height = .{ .definite = fmax(avail.height, 0) } },
    });
    defer layout_output.deinit(gpa);
    const size = layout_output.size;
    const scrollable_overflow_rect = layout_output.scrollable_overflow_rect;
    const is_rtl_row = direction.isRow() and layout_direction.isRtl();
    const is_rtl_column = direction.isColumn() and layout_direction.isRtl();
    const main_relative_inset = item.relative_inset.main(direction);
    const cross_relative_inset = item.relative_inset.cross(direction);
    const effective_line_offset_cross = if (is_rtl_column) 0 else line_offset_cross;
    const offset_main = if (is_rtl_row)
        total_offset_main.* - item.offset_main - item.margin.mainEnd(direction) - main_relative_inset - size.width
    else
        total_offset_main.* + item.offset_main + item.margin.mainStart(direction) + main_relative_inset;
    const offset_cross = total_offset_cross + item.offset_cross + effective_line_offset_cross + item.margin.crossStart(direction) + cross_relative_inset;

    const inner_baseline = common.childFirstBaseline(layout_output.baselines.first, size.height, item.overflow.y) orelse size.height;
    if (direction.isRow()) {
        item.baseline = total_offset_cross + item.offset_cross + effective_line_offset_cross + item.margin.crossStart(direction) + inner_baseline;
    } else {
        item.baseline = total_offset_main.* + item.offset_main + item.margin.mainStart(direction) + inner_baseline;
    }
    const location: Point(f32) = if (direction.isRow()) .{ .x = offset_main, .y = offset_cross } else .{ .x = offset_cross, .y = offset_main };
    const scrollbar_size: Size(f32) = .{
        .width = if (item.overflow.y == .scroll) item.scrollbar_width else 0,
        .height = if (item.overflow.x == .scroll) item.scrollbar_width else 0,
    };
    tree.setUnroundedLayout(item.node, &.{
        .order = item.order,
        .size = size,
        .scrollable_overflow_rect = scrollable_overflow_rect,
        .scrollbar_size = scrollbar_size,
        .location = location,
        .padding = item.padding,
        .border = item.border,
        .margin = item.margin,
    });
    item.oof_candidates = layout_output.oof_candidates.take();
    if (!item.oof_candidates.isEmpty()) item.oof_candidates.translate(location);
    if (is_rtl_row) {
        total_offset_main.* -= item.offset_main + item.margin.mainAxisSum(direction) + size.main(direction);
    } else {
        total_offset_main.* += item.offset_main + item.margin.mainAxisSum(direction) + size.main(direction);
    }
    const contribution_location: Point(f32) = .{ .x = location.x - constants.padding_box_inset.left, .y = location.y - constants.padding_box_inset.top };
    total_overflow_rect.* = total_overflow_rect.unionWith(common.computeScrollableOverflowContribution(
        contribution_location,
        size,
        scrollable_overflow_rect.rect(),
        item.border,
        item.overflow,
        item.contain,
        overflow_container,
        item.margin,
    ));
}

fn calculateLayoutLine(
    tree: anytype,
    line: *FlexLine,
    total_offset_cross: *f32,
    overflow_rect: *Rect(f32),
    overflow_container: *const common.ScrollableOverflowContainer,
    constants: *const AlgoConstants,
) Error!void {
    const container_size = constants.container_size;
    const padding_border = constants.content_box_inset;
    const direction = constants.dir;
    const layout_direction = constants.layout_direction;
    var total_offset_main = if (layout_direction.isRtl() and direction.isRow())
        container_size.width - padding_border.mainEnd(direction)
    else
        padding_border.mainStart(direction);
    const line_offset_cross = line.offset_cross;
    const is_rtl_column = layout_direction.isRtl() and direction.isColumn();
    if (is_rtl_column) total_offset_cross.* -= line_offset_cross + line.cross_size;
    const n = line.items.len;
    for (0..n) |i| {
        const item = if (direction.isReverse()) &line.items[n - 1 - i] else &line.items[i];
        try calculateFlexItem(tree, item, &total_offset_main, total_offset_cross.*, line_offset_cross, overflow_rect, overflow_container, constants);
    }
    if (!is_rtl_column) total_offset_cross.* += line_offset_cross + line.cross_size;
}

fn finalLayoutPass(tree: anytype, flex_lines: []FlexLine, constants: *const AlgoConstants) Error!Rect(f32) {
    const overflow_container: common.ScrollableOverflowContainer = .{
        .parent_is_scroll_container = constants.is_scroll_container,
        .parent_size = constants.container_size.sub(constants.border.sumAxes()).sub(.{ .width = constants.scrollbar_gutter.x, .height = constants.scrollbar_gutter.y }),
        .reversed = constants.scrollOriginReversed(),
        .padding = constants.padding,
    };
    var total_offset_cross = if (constants.is_column and constants.layout_direction.isRtl())
        constants.container_size.width - constants.content_box_inset.crossEnd(constants.dir)
    else
        constants.content_box_inset.crossStart(constants.dir);
    var overflow_rect = geo.rect_zero;
    const n = flex_lines.len;
    for (0..n) |i| {
        const line = if (constants.is_wrap_reverse) &flex_lines[n - 1 - i] else &flex_lines[i];
        try calculateLayoutLine(tree, line, &total_offset_cross, &overflow_rect, &overflow_container, constants);
    }
    const client_width = fmax(constants.container_size.width - constants.border.horizontalAxisSum() - constants.scrollbar_gutter.x, 0);
    if (constants.layout_direction.isRtl()) {
        overflow_rect = overflow_rect.unionWith(.{ .left = 0, .right = client_width, .top = 0, .bottom = 0 });
    }
    if (constants.is_scroll_container) {
        overflow_rect = overflow_rect.unionWith(.{
            .left = if (constants.layout_direction.isRtl()) fmin(client_width - (constants.content_box_inset.left - constants.border.left - constants.scrollbar_gutter.x), 0) else 0,
            .right = if (constants.layout_direction.isRtl()) client_width else constants.content_box_inset.right - constants.border.right - constants.scrollbar_gutter.x,
            .top = 0,
            .bottom = constants.content_box_inset.bottom - constants.border.bottom - constants.scrollbar_gutter.y,
        });
    }
    return overflow_rect;
}

fn collectOofCandidates(tree: anytype, node: NodeId, constants: *const AlgoConstants, flex_lines: []FlexLine, candidates: *OofCandidates) Error!void {
    const gpa = tree.allocator();
    const dir = constants.dir;
    const container_size = constants.container_size;
    const content_box_inset = constants.content_box_inset;
    const main_is_rtl = constants.is_row and constants.layout_direction.isRtl();
    const cross_is_rtl = !constants.is_row and constants.layout_direction.isRtl();
    const main_axis_flex_start_reversed = dir.isReverse() != main_is_rtl;
    const cross_axis_flex_start_reversed = constants.is_wrap_reverse != cross_is_rtl;
    const main_area: Line(f32) = .{ .start = content_box_inset.mainStart(dir), .end = container_size.main(dir) - content_box_inset.mainEnd(dir) };
    const cross_area: Line(f32) = .{ .start = content_box_inset.crossStart(dir), .end = container_size.cross(dir) - content_box_inset.crossEnd(dir) };

    // In-flow items with candidates, in document order (lines are contiguous slices of the items)
    var line_idx: usize = 0;
    var item_idx: usize = 0;
    const nextItemWithCandidates = struct {
        fn f(lines: []FlexLine, li: *usize, ii: *usize) ?*FlexItem {
            while (li.* < lines.len) {
                const line = &lines[li.*];
                while (ii.* < line.items.len) {
                    const it = &line.items[ii.*];
                    if (!it.oof_candidates.isEmpty()) return it;
                    ii.* += 1;
                }
                li.* += 1;
                ii.* = 0;
            }
            return null;
        }
    }.f;

    const n = tree.childCount(node);
    var order: usize = 0;
    while (order < n) : (order += 1) {
        const child = tree.childId(node, order);
        const cs: *const Style = tree.getStyle(child);
        const position = cs.position;
        if (cs.boxGenerationMode() == .none) continue;
        if (!position.isOutOfFlow()) {
            if (nextItemWithCandidates(flex_lines, &line_idx, &item_idx)) |it| {
                if (it.order == order) {
                    try candidates.append(gpa, &it.oof_candidates);
                    item_idx += 1;
                }
            }
            continue;
        }
        const align_self = resolveNormalAlignment(cs.align_self orelse constants.align_items).resolveSelfRelative(cs.direction, constants.layout_direction, constants.is_column);
        const main_keyword = constants.justify_content.keyword;
        const main_start_position = switch (main_keyword) {
            .start => !main_is_rtl,
            .end => main_is_rtl,
            else => true,
        };
        const main_edge: AxisStaticEdge = switch (main_keyword) {
            .space_between, .normal, .stretch, .flex_start => if (!main_axis_flex_start_reversed) .start else .end,
            .flex_end => if (main_axis_flex_start_reversed) .start else .end,
            .start, .end => if (main_start_position) .start else .end,
            .space_evenly, .space_around, .center => .center,
        };
        const cross_keyword = crossEdgeFor(align_self.keyword, cross_is_rtl, cross_axis_flex_start_reversed);
        const cross_fallback = crossEdgeFor(common.resolveSelfAlignmentSafety(align_self, true), cross_is_rtl, cross_axis_flex_start_reversed);
        const cross: AxisStaticPosition = .{ .area = cross_area, .@"align" = .{ .keyword = cross_keyword, .safety = align_self.safety, .fallback = cross_fallback } };
        const main: AxisStaticPosition = .{ .area = main_area, .@"align" = .fromKeyword(main_edge) };
        try candidates.push(gpa, .{
            .node = child,
            .order = @intCast(order),
            .position = position,
            .static_position = if (constants.is_row) .{ .x = main, .y = cross } else .{ .x = cross, .y = main },
        });
    }
}

fn crossEdgeFor(keyword: style_mod.AlignItemsKeyword, cross_is_rtl: bool, reversed: bool) AxisStaticEdge {
    const start_position = switch (keyword) {
        .start, .baseline => !cross_is_rtl,
        .end => cross_is_rtl,
        else => true,
    };
    return switch (keyword) {
        .start, .end, .baseline => if (start_position) .start else .end,
        .stretch, .flex_start => if (!reversed) .start else .end,
        .flex_end => if (reversed) .start else .end,
        .center => .center,
        .normal, .self_start, .self_end => unreachable,
    };
}

/// `flex-wrap: balance`: divide items into lines minimizing the sum of squared line sizes
/// (port of the `balance` module of flexbox.rs).
pub const balance = struct {
    const infeasible: f64 = std.math.inf(f64);

    fn toSize(value: f32) f64 {
        return std.math.clamp(@as(f64, value), 0.0, @as(f64, std.math.floatMax(f32)));
    }

    const LineSizes = struct {
        sums: []const f64,
        zero: []const bool,
        gap_between_items: f64,
        limit: f64,

        fn itemCount(self: *const LineSizes) usize {
            return self.sums.len;
        }
        fn isZeroItem(self: *const LineSizes, index: usize) bool {
            return self.zero[index];
        }
        fn lineSize(self: *const LineSizes, start: usize, end: usize) f64 {
            const start_sum = if (start == 0) 0.0 else self.sums[start - 1];
            return self.sums[end] - start_sum - self.gap_between_items;
        }
        fn lineCost(self: *const LineSizes, start: usize, end: usize) f64 {
            const size = self.lineSize(start, end);
            if (end > start and size > self.limit) return infeasible;
            return size * size;
        }
    };

    const Row = struct {
        sizes: *const LineSizes,
        fit_ends: []const u32,
        prev: []const f64,
        nonzero_ends: []const u32,
        max_end: usize,
    };

    fn partitionPoint(ends: []const u32, comptime pred: fn (u32, usize) bool, arg: usize) usize {
        var lo: usize = 0;
        var hi: usize = ends.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (pred(ends[mid], arg)) lo = mid + 1 else hi = mid;
        }
        return lo;
    }
    fn lessThan(end: u32, start: usize) bool {
        return end < start;
    }
    fn lessOrEqual(end: u32, max_end: usize) bool {
        return end <= max_end;
    }

    fn fillRow(row: *const Row, cur: []f64, opts: []u32, start_lo: usize, start_hi: usize, col_lo: usize, col_hi: usize) void {
        if (start_lo > start_hi) return;
        const start = start_lo + (start_hi - start_lo) / 2;
        const first_col = col_lo + partitionPoint(row.nonzero_ends[col_lo..col_hi], lessThan, start);
        var min_cost = infeasible;
        var min_col: ?usize = null;
        var col = first_col;
        while (col < col_hi) : (col += 1) {
            const end: usize = row.nonzero_ends[col];
            const line_cost = row.sizes.lineCost(start, end);
            if (line_cost == infeasible) break;
            const cost = line_cost + row.prev[end + 1];
            if (cost <= min_cost) {
                min_cost = cost;
                min_col = col;
            }
        }
        var min_end: ?usize = if (min_col) |mc| row.nonzero_ends[mc] else null;
        const zero_end = @min(@as(usize, row.fit_ends[start]), row.max_end);
        if (row.sizes.isZeroItem(zero_end + 1)) {
            const cost = row.sizes.lineCost(start, zero_end) + row.prev[zero_end + 1];
            if (cost < min_cost or (cost == min_cost and (min_end == null or min_end.? < zero_end))) {
                min_cost = cost;
                min_end = zero_end;
            }
        }
        cur[start] = min_cost;
        opts[start] = @intCast(min_end orelse start);
        if (start > start_lo) {
            const hi = if (min_col) |mc| mc + 1 else col_hi;
            fillRow(row, cur, opts, start_lo, start - 1, col_lo, hi);
        }
        if (start < start_hi) {
            const lo = min_col orelse first_col;
            fillRow(row, cur, opts, start + 1, start_hi, lo, col_hi);
        }
    }

    /// The number of items on each line (caller frees the slice).
    pub fn balancedLineItemCounts(gpa: std.mem.Allocator, item_sizes: []const f32, line_limit: f32, gap: f32, min_line_count: usize) Error![]usize {
        const item_count = item_sizes.len;
        std.debug.assert(item_count > 0);
        const gap_between_items = toSize(gap);
        const limit: f64 = line_limit;
        const sums = try gpa.alloc(f64, item_count);
        defer gpa.free(sums);
        const zero = try gpa.alloc(bool, item_count);
        defer gpa.free(zero);
        var sum: f64 = 0;
        for (item_sizes, 0..) |s, i| {
            const size = toSize(s);
            sum += size + gap_between_items;
            sums[i] = sum;
            zero[i] = size == 0.0;
        }
        const sizes: LineSizes = .{ .sums = sums, .zero = zero, .gap_between_items = gap_between_items, .limit = limit };

        // suffix greedy line counts
        const suffix_greedy = try gpa.alloc(u32, item_count + 1);
        defer gpa.free(suffix_greedy);
        @memset(suffix_greedy, 0);
        {
            var line_end = item_count;
            var start = item_count;
            while (start > 0) {
                start -= 1;
                while (line_end > start + 1 and sizes.lineSize(start, line_end - 1) > sizes.limit) line_end -= 1;
                suffix_greedy[start] = 1 + suffix_greedy[line_end];
            }
        }
        const line_count = @max(@as(usize, suffix_greedy[0]), std.math.clamp(min_line_count, 1, item_count));
        var item_counts: std.ArrayList(usize) = .empty;
        errdefer item_counts.deinit(gpa);
        try item_counts.ensureTotalCapacity(gpa, line_count);
        if (line_count == item_count) {
            for (0..item_count) |_| item_counts.appendAssumeCapacity(1);
            return item_counts.toOwnedSlice(gpa);
        }
        // fit ends
        const fit_ends = try gpa.alloc(u32, item_count);
        defer gpa.free(fit_ends);
        {
            var fit_end: usize = 0;
            for (0..item_count) |start| {
                if (fit_end < start) fit_end = start;
                while (fit_end + 1 < item_count and sizes.lineSize(start, fit_end + 1) <= sizes.limit) fit_end += 1;
                fit_ends[start] = @intCast(fit_end);
            }
        }
        var nonzero_ends: std.ArrayList(u32) = .empty;
        defer nonzero_ends.deinit(gpa);
        for (0..item_count - 1) |end| {
            if (!sizes.isZeroItem(end + 1)) try nonzero_ends.append(gpa, @intCast(end));
        }
        var prev = try gpa.alloc(f64, item_count);
        defer gpa.free(prev);
        for (0..item_count) |start| prev[start] = sizes.lineCost(start, item_count - 1);
        var cur = try gpa.alloc(f64, item_count);
        defer gpa.free(cur);
        @memset(cur, infeasible);
        const opts = try gpa.alloc(u32, (line_count - 1) * item_count);
        defer gpa.free(opts);
        @memset(opts, 0);
        var lines: usize = 2;
        while (lines <= line_count) : (lines += 1) {
            const max_end = item_count - lines;
            var first_start: usize = 0;
            while (first_start < max_end and suffix_greedy[first_start] > lines) {
                cur[first_start] = infeasible;
                first_start += 1;
            }
            const col_hi = partitionPoint(nonzero_ends.items, lessOrEqual, max_end);
            const row: Row = .{ .sizes = &sizes, .fit_ends = fit_ends, .prev = prev, .nonzero_ends = nonzero_ends.items, .max_end = max_end };
            fillRow(&row, cur, opts[(lines - 2) * item_count .. (lines - 1) * item_count], first_start, max_end, 0, col_hi);
            std.mem.swap([]f64, &prev, &cur);
        }
        var start: usize = 0;
        lines = line_count;
        while (lines >= 2) : (lines -= 1) {
            const end: usize = opts[(lines - 2) * item_count + start];
            item_counts.appendAssumeCapacity(end - start + 1);
            start = end + 1;
        }
        item_counts.appendAssumeCapacity(item_count - start);
        return item_counts.toOwnedSlice(gpa);
    }

    test "balance: zero-sized item rule" {
        const t = std.testing;
        const gpa = t.allocator;
        const a = try balancedLineItemCounts(gpa, &.{ 70, 0, 20 }, 100, 10, 1);
        defer gpa.free(a);
        try t.expectEqualSlices(usize, &.{ 2, 1 }, a);
        const b = try balancedLineItemCounts(gpa, &.{ 150, 0, 30 }, 100, 0, 1);
        defer gpa.free(b);
        try t.expectEqualSlices(usize, &.{ 1, 2 }, b);
        const c = try balancedLineItemCounts(gpa, &.{ 70, 0, 0 }, 100, 0, 2);
        defer gpa.free(c);
        try t.expectEqualSlices(usize, &.{ 2, 1 }, c);
    }
};
