//! Out-of-flow (absolute and fixed) positioning (port of taffy/src/compute/oof.rs).
//!
//! Layout algorithms do not lay out their out-of-flow children. They report them as candidates
//! (with their static position) in `LayoutOutput.oof_candidates`. Each container then claims the
//! candidates it is the containing block for (`compute_oof_layout`, run by the dispatcher after
//! the container's own layout), and the rest bubble up to the root.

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
const NodeId = tree_mod.NodeId;
const Error = tree_mod.Error;
const Layout = tree_mod.Layout;
const LayoutInput = tree_mod.LayoutInput;
const LayoutOutput = tree_mod.LayoutOutput;
const OofCandidate = tree_mod.OofCandidate;
const OofCandidates = tree_mod.OofCandidates;
const AxisStaticEdge = tree_mod.AxisStaticEdge;
const AxisStaticPosition = tree_mod.AxisStaticPosition;

pub fn resolveStaticOffset(static_position: Point(AxisStaticPosition), final_size: Size(f32), resolved_margin: Rect(f32)) Point(f32) {
    return .{
        .x = resolveStaticOffsetAxis(static_position.x, final_size.width, .{ .start = resolved_margin.left, .end = resolved_margin.right }),
        .y = resolveStaticOffsetAxis(static_position.y, final_size.height, .{ .start = resolved_margin.top, .end = resolved_margin.bottom }),
    };
}

fn resolveStaticOffsetAxis(sp: AxisStaticPosition, size: f32, margin: Line(f32)) f32 {
    const margin_box_size = size + margin.start + margin.end;
    const overflows = sp.@"align".safety == .safe and margin_box_size > sp.area.end - sp.area.start;
    const keyword = if (overflows) sp.@"align".fallback else sp.@"align".keyword;
    return alignInLine(sp.area, margin_box_size, keyword) + margin.start;
}

fn alignInLine(container: Line(f32), size: f32, edge: AxisStaticEdge) f32 {
    return switch (edge) {
        .start => container.start,
        .end => container.end - size,
        .center => (container.start + container.end - size) / 2,
    };
}

const OofAlignment = enum {
    normal,
    stretch,
    start,
    center,
    end,

    fn fromResolved(alignment: style_mod.AlignSelf) OofAlignment {
        return switch (alignment.keyword) {
            .normal => .normal,
            .stretch => .stretch,
            .center => .center,
            .end, .flex_end, .self_end => .end,
            .start, .flex_start, .self_start, .baseline => .start,
        };
    }
    fn physicalEdge(self: OofAlignment, reversed: bool) AxisStaticEdge {
        return switch (self) {
            .center => .center,
            .end => if (reversed) .start else .end,
            .normal, .stretch, .start => if (reversed) .end else .start,
        };
    }
};

const OofAxis = struct {
    cb_size: f32,
    inset: Line(?f32),
    margin: Line(?f32),
    static_position: AxisStaticPosition,
    alignment: OofAlignment,
    safety: style_mod.AlignmentSafety,
    is_inline: bool,
    reversed: bool,
    is_scroll_axis: bool,

    fn startEdge(self: *const OofAxis) AxisStaticEdge {
        return if (self.reversed) .end else .start;
    }
    fn endEdge(self: *const OofAxis) AxisStaticEdge {
        return if (self.reversed) .start else .end;
    }

    fn insetModifiedContainingBlock(self: *const OofAxis) Line(f32) {
        var imcb: Line(f32) = undefined;
        var weaker_edge: AxisStaticEdge = undefined;
        if (self.inset.start != null and self.inset.end != null) {
            imcb = .{ .start = self.inset.start.?, .end = self.cb_size - self.inset.end.? };
            weaker_edge = self.endEdge();
        } else if (self.inset.start) |start| {
            imcb = .{ .start = start, .end = self.cb_size };
            weaker_edge = .end;
        } else if (self.inset.end) |end| {
            imcb = .{ .start = 0, .end = self.cb_size - end };
            weaker_edge = .start;
        } else {
            const sp = self.static_position;
            imcb = switch (sp.@"align".keyword) {
                .start => .{ .start = sp.area.start, .end = self.cb_size },
                .end => .{ .start = 0, .end = sp.area.end },
                .center => blk: {
                    const center = (sp.area.start + sp.area.end) / 2;
                    const start_distance = center;
                    const end_distance = self.cb_size - center;
                    if (@abs(start_distance) <= @abs(end_distance)) {
                        break :blk .{ .start = 0, .end = 2 * start_distance };
                    } else {
                        break :blk .{ .start = self.cb_size - 2 * end_distance, .end = self.cb_size };
                    }
                },
            };
            weaker_edge = self.endEdge();
        }
        if (imcb.end < imcb.start) {
            if (weaker_edge == .start) imcb.start = imcb.end else imcb.end = imcb.start;
        }
        return imcb;
    }

    fn imcbSize(self: *const OofAxis) f32 {
        const imcb = self.insetModifiedContainingBlock();
        return imcb.end - imcb.start;
    }

    fn stretchFitSize(self: *const OofAxis) f32 {
        const non_auto_margin_sum = (self.margin.start orelse 0) + (self.margin.end orelse 0);
        return fmax(self.imcbSize() - non_auto_margin_sum, 0);
    }

    fn isStretchSized(self: *const OofAxis, is_replaced: bool, is_table: bool) bool {
        const no_auto_inset = self.inset.start != null and self.inset.end != null;
        return no_auto_inset and switch (self.alignment) {
            .stretch => true,
            .normal => !is_replaced and !is_table,
            else => false,
        };
    }

    fn resolveMargins(self: *const OofAxis, size: f32) Line(f32) {
        const both_insets = self.inset.start != null and self.inset.end != null;
        const imcb = self.insetModifiedContainingBlock();
        const free_space = imcb.end - imcb.start - size;
        if (self.margin.start != null and self.margin.end != null) return .{ .start = self.margin.start.?, .end = self.margin.end.? };
        if (!both_insets) return .{ .start = self.margin.start orelse 0, .end = self.margin.end orelse 0 };
        if (self.margin.start) |start| return .{ .start = start, .end = free_space - start };
        if (self.margin.end) |end| return .{ .start = free_space - end, .end = end };
        if (free_space < 0 and self.is_inline) {
            return if (self.reversed) .{ .start = free_space, .end = 0 } else .{ .start = 0, .end = free_space };
        }
        return .{ .start = free_space / 2, .end = free_space / 2 };
    }

    fn position(self: *const OofAxis, size: f32, margin: Line(f32)) f32 {
        const imcb = self.insetModifiedContainingBlock();
        const has_start = self.inset.start != null;
        const has_end = self.inset.end != null;
        if (!has_start and !has_end) {
            const sp = self.static_position;
            const margin_box_size = size + margin.start + margin.end;
            const offset = if (sp.@"align".safety == .safe and margin_box_size > imcb.end - imcb.start)
                alignInLine(imcb, margin_box_size, self.startEdge())
            else
                alignInLine(sp.area, margin_box_size, sp.@"align".keyword);
            return offset + margin.start;
        }
        if (has_start and !has_end) return imcb.start + margin.start;
        if (!has_start and has_end) return imcb.end - size - margin.end;
        // Both insets: auto margins have already absorbed all of the free space
        if (self.margin.start == null or self.margin.end == null) return imcb.start + margin.start;
        const margin_box_size = size + margin.start + margin.end;
        const imcb_size = imcb.end - imcb.start;
        const edge = self.alignment.physicalEdge(self.reversed);
        const margin_box_start = switch (self.safety) {
            .unsafe => alignInLine(imcb, margin_box_size, edge),
            .safe => alignInLine(imcb, margin_box_size, if (margin_box_size > imcb_size) self.startEdge() else edge),
            .default => blk: {
                if (margin_box_size <= imcb_size or self.alignment == .normal) break :blk alignInLine(imcb, margin_box_size, edge);
                var limit: Line(f32) = .{ .start = fmin(imcb.start, 0), .end = fmax(imcb.end, self.cb_size) };
                if (self.is_scroll_axis) {
                    if (self.reversed) limit.start = -std.math.inf(f32) else limit.end = std.math.inf(f32);
                }
                if (margin_box_size <= limit.end - limit.start) {
                    const start = alignInLine(imcb, margin_box_size, edge);
                    break :blk fmax(fmin(start, limit.end - margin_box_size), limit.start);
                }
                break :blk alignInLine(limit, margin_box_size, self.startEdge());
            },
        };
        return margin_box_start + margin.start;
    }
};

/// Lay out the out-of-flow candidates for which `node` is the containing block (run by the
/// dispatcher after a full layout of `node`). Unclaimed candidates stay in `output`.
pub fn computeOofLayout(tree: anytype, node: NodeId, output: *LayoutOutput) Error!void {
    const area = output.oof_positioning_area orelse return;
    if (output.oof_candidates.isEmpty()) {
        tree.clearHoistedChildren(node);
        return;
    }
    const gpa = tree.allocator();
    const st = tree.getStyle(node);
    const direction = st.direction;
    const claims = st.isContainingBlock();
    var candidates = output.oof_candidates.take();
    defer candidates.deinit(gpa);
    const reversed = output.scrollable_overflow_rect.isReversed();
    var result = try computeOofLayoutForAreaWithOrigin(tree, node, candidates.slice(), area, direction, claims, reversed);
    defer result.hoisted.deinit(gpa);
    tree.clearHoistedChildren(node);
    try tree.addHoistedChildren(node, result.hoisted.items);
    output.oof_candidates = result.unclaimed;
    const overflow = tree.getStyle(node).overflow;
    output.scrollable_overflow_rect = common.finalizeScrollableOverflow(
        output.scrollable_overflow_rect.rect().unionWith(result.scrollable_overflow_rect),
        area.size,
        reversed,
        overflow.x.isScrollContainer() or overflow.y.isScrollContainer(),
    );
}

pub const OofLayoutResult = struct {
    hoisted: std.ArrayList(NodeId),
    unclaimed: OofCandidates,
    scrollable_overflow_rect: Rect(f32),
};

/// Lay out `candidates` against an explicit positioning area (Taffy's public
/// `compute_oof_layout_for_area`, for trees that run positioning passes themselves).
pub fn computeOofLayoutForArea(tree: anytype, geometry_owner: NodeId, candidates: []const OofCandidate, area: tree_mod.OofPositioningArea, direction: style_mod.Direction, claims: style_mod.ContainingBlockClaims) Error!OofLayoutResult {
    return computeOofLayoutForAreaWithOrigin(tree, geometry_owner, candidates, area, direction, claims, .{ .x = direction.isRtl(), .y = false });
}

fn computeOofLayoutForAreaWithOrigin(
    tree: anytype,
    geometry_owner: NodeId,
    candidates: []const OofCandidate,
    area: tree_mod.OofPositioningArea,
    direction: style_mod.Direction,
    claims: style_mod.ContainingBlockClaims,
    reversed: Point(bool),
) Error!OofLayoutResult {
    const gpa = tree.allocator();
    const overflow = tree.getStyle(geometry_owner).overflow;
    var hoisted: std.ArrayList(NodeId) = .empty;
    errdefer hoisted.deinit(gpa);
    var unclaimed: OofCandidates = .{};
    errdefer unclaimed.deinit(gpa);
    const rect = try performOofLayout(tree, geometry_owner, candidates, area.size, area.offset, direction, claims, overflow, reversed, &hoisted, &unclaimed);
    const final = common.finalizeScrollableOverflow(rect, area.size, reversed, overflow.x.isScrollContainer() or overflow.y.isScrollContainer()).rect();
    return .{ .hoisted = hoisted, .unclaimed = unclaimed, .scrollable_overflow_rect = final };
}

pub const OofBoxLayout = struct {
    layout: Layout,
    surfaced: OofCandidates,
    overflow: Point(style_mod.Overflow),
    contain: style_mod.Contain,
};

/// Lay out one out-of-flow box. If `root_is_cached` is given, it is set to whether the box's
/// final layout is served from the cache (used by the root positioning pass).
pub fn layoutOofBox(
    tree: anytype,
    candidate: OofCandidate,
    area_size_in: Size(f32),
    area_offset_in: Point(f32),
    direction: style_mod.Direction,
    container_overflow: Point(style_mod.Overflow),
    grid_owner: ?NodeId,
    root_is_cached: ?*bool,
) Error!OofBoxLayout {
    const gpa = tree.allocator();
    const c = common.calcOf(tree);
    const cs = tree.getStyle(candidate.node);
    // If the containing block is a grid container, the box is positioned against the grid area
    // of its grid-placement properties (which falls back to the passed area for `auto`).
    var area_size = area_size_in;
    var area_offset = area_offset_in;
    const T = @typeInfo(@TypeOf(tree)).pointer.child;
    if (comptime @hasDecl(T, "getDetailedGridInfo")) {
        if (grid_owner) |owner| if (tree.getDetailedGridInfo(owner)) |info| {
            const area = info.resolveAbsoluteGridArea(cs.grid_row, cs.grid_column, direction, .{
                .left = area_offset.x,
                .right = area_offset.x + area_size.width,
                .top = area_offset.y,
                .bottom = area_offset.y + area_size.height,
            });
            area_size = .{ .width = area.right - area.left, .height = area.bottom - area.top };
            area_offset = .{ .x = area.left, .y = area.top };
        };
    }
    const area_width = area_size.width;
    const area_height = area_size.height;
    const aspect_ratio = cs.aspect_ratio;
    const margin = style_mod.resolveRectToOption(cs.margin, area_width, c);
    const padding = style_mod.resolveRectOrZero(cs.padding, area_width, c);
    const border = style_mod.resolveRectOrZero(cs.border, area_width, c);
    const padding_border_sum = padding.add(border).sumAxes();
    const box_sizing_adjustment = if (cs.box_sizing == .content_box) padding_border_sum else geo.size_zero;

    const left = cs.inset.left.maybeResolve(area_width, c);
    const right = cs.inset.right.maybeResolve(area_width, c);
    const top = cs.inset.top.maybeResolve(area_height, c);
    const bottom = cs.inset.bottom.maybeResolve(area_height, c);

    const area_opt = area_size.toOptional();
    const size_style = cs.size;
    const style_size = mm.maybeAdd(style_mod.resolveSize(size_style, area_opt, c).maybeApplyAspectRatio(aspect_ratio), box_sizing_adjustment);
    var min_size = mm.maybeMax(
        mm.maybeAdd(style_mod.resolveSize(cs.min_size, area_opt, c).maybeApplyAspectRatio(aspect_ratio), box_sizing_adjustment).orElse(padding_border_sum.toOptional()),
        padding_border_sum,
    );
    const max_size = mm.maybeAdd(style_mod.resolveSize(cs.max_size, area_opt, c).maybeApplyAspectRatio(aspect_ratio), box_sizing_adjustment);
    var known_dimensions = mm.maybeClamp(style_size, min_size, max_size);

    const is_replaced = cs.isReplaced();
    const is_table = cs.isTable();
    const item_direction = cs.direction;
    const justify_self = (cs.justify_self orelse style_mod.AlignSelf.normal).resolveSelfRelative(item_direction, direction, true);
    const align_self = (cs.align_self orelse style_mod.AlignSelf.normal).resolveSelfRelative(item_direction, direction, false);
    const overflow = cs.overflow;
    const scrollbar_width = cs.scrollbar_width;
    const contain = cs.contain;

    const static_position: Point(AxisStaticPosition) = .{
        .x = .{ .area = .{ .start = candidate.static_position.x.area.start - area_offset.x, .end = candidate.static_position.x.area.end - area_offset.x }, .@"align" = candidate.static_position.x.@"align" },
        .y = .{ .area = .{ .start = candidate.static_position.y.area.start - area_offset.y, .end = candidate.static_position.y.area.end - area_offset.y }, .@"align" = candidate.static_position.y.@"align" },
    };

    const horizontal: OofAxis = .{
        .cb_size = area_width,
        .inset = .{ .start = left, .end = right },
        .margin = .{ .start = margin.left, .end = margin.right },
        .static_position = static_position.x,
        .alignment = .fromResolved(justify_self),
        .safety = justify_self.safety,
        .is_inline = true,
        .reversed = direction.isRtl(),
        .is_scroll_axis = container_overflow.x.isScrollContainer(),
    };
    const vertical: OofAxis = .{
        .cb_size = area_height,
        .inset = .{ .start = top, .end = bottom },
        .margin = .{ .start = margin.top, .end = margin.bottom },
        .static_position = static_position.y,
        .alignment = .fromResolved(align_self),
        .safety = align_self.safety,
        .is_inline = false,
        .reversed = false,
        .is_scroll_axis = container_overflow.y.isScrollContainer(),
    };

    const stretch_fit_size: Size(f32) = .{ .width = horizontal.stretchFitSize(), .height = vertical.stretchFitSize() };
    var avail = stretch_fit_size;
    if (is_table) {
        const nam: Rect(f32) = .{ .left = margin.left orelse 0, .right = margin.right orelse 0, .top = margin.top orelse 0, .bottom = margin.bottom orelse 0 };
        avail = avail.f32Min(.{
            .width = fmax(area_width - nam.horizontalAxisSum(), 0),
            .height = fmax(area_height - nam.verticalAxisSum(), 0),
        });
    }
    const avail_clamped = mm.maybeClamp(avail, min_size, max_size);
    const available_space: Size(AvailableSpace) = .{ .width = .{ .definite = avail_clamped.width }, .height = .{ .definite = avail_clamped.height } };

    if (size_style.width.isSizingKeyword() or size_style.height.isSizingKeyword()) {
        try common.resolveAbsoluteSizingKeywords(tree, candidate.node, &known_dimensions, size_style, area_size, .{ .left = left, .right = right, .top = top, .bottom = bottom }, margin, .content_size);
        known_dimensions = mm.maybeClamp(known_dimensions.maybeApplyAspectRatio(aspect_ratio), min_size, max_size);
    }

    const stretch_width = known_dimensions.width == null and horizontal.isStretchSized(is_replaced, is_table);
    const stretch_height = known_dimensions.height == null and vertical.isStretchSized(is_replaced, is_table);
    const both_explicit_stretch = horizontal.alignment == .stretch and vertical.alignment == .stretch;
    const stretch_aspect_ratio: ?f32 = if (stretch_width and stretch_height and both_explicit_stretch) null else aspect_ratio;
    if (stretch_width) {
        if (is_table) {
            min_size.width = fmax(min_size.width orelse 0, stretch_fit_size.width);
        } else {
            known_dimensions.width = stretch_fit_size.width;
            known_dimensions = mm.maybeClamp(known_dimensions.maybeApplyAspectRatio(stretch_aspect_ratio), min_size, max_size);
        }
    }
    if (known_dimensions.height == null and stretch_height) {
        if (is_table) {
            min_size.height = fmax(min_size.height orelse 0, stretch_fit_size.height);
        } else {
            known_dimensions.height = stretch_fit_size.height;
            known_dimensions = mm.maybeClamp(known_dimensions.maybeApplyAspectRatio(stretch_aspect_ratio), min_size, max_size);
        }
    }

    var final_size: Size(f32) = undefined;
    if (known_dimensions.width != null and known_dimensions.height != null) {
        final_size = .{ .width = known_dimensions.width.?, .height = known_dimensions.height.? };
    } else {
        const measured = try common.measureChildSizeBoth(tree, candidate.node, known_dimensions, area_opt, available_space, .content_size, geo.line_false);
        final_size = known_dimensions.unwrapOr(measured);
    }
    final_size = mm.maybeClamp(final_size, min_size, max_size);

    const layout_input: LayoutInput = .{
        .known_dimensions = final_size.toOptional(),
        .parent_size = area_opt,
        .available_space = available_space,
        .sizing_mode = .content_size,
        .axis = .both,
        .run_mode = .perform_layout,
    };
    if (root_is_cached) |flag| {
        if (try tree.cacheGet(candidate.node, &layout_input)) |cached| {
            var cc = cached;
            cc.deinit(gpa);
            flag.* = true;
        } else flag.* = false;
    }
    var layout_output = try tree.computeChildLayout(candidate.node, layout_input);
    errdefer layout_output.deinit(gpa);

    const horizontal_margin = horizontal.resolveMargins(final_size.width);
    const vertical_margin = vertical.resolveMargins(final_size.height);
    const resolved_margin: Rect(f32) = .{ .left = horizontal_margin.start, .right = horizontal_margin.end, .top = vertical_margin.start, .bottom = vertical_margin.end };
    const location: Point(f32) = .{
        .x = horizontal.position(final_size.width, horizontal_margin) + area_offset.x,
        .y = vertical.position(final_size.height, vertical_margin) + area_offset.y,
    };
    const scrollbar_size: Size(f32) = .{
        .width = if (overflow.y == .scroll) scrollbar_width else 0,
        .height = if (overflow.x == .scroll) scrollbar_width else 0,
    };
    const layout: Layout = .{
        .order = candidate.order,
        .size = final_size,
        .scrollable_overflow_rect = layout_output.scrollable_overflow_rect,
        .scrollbar_size = scrollbar_size,
        .location = location,
        .padding = padding,
        .border = border,
        .margin = resolved_margin,
    };
    tree.setUnroundedLayout(candidate.node, &layout);
    return .{ .layout = layout, .surfaced = layout_output.oof_candidates.take(), .overflow = overflow, .contain = contain };
}

/// Lay out the claimed candidates (and any claimed candidates surfaced from inside them), append
/// the laid-out nodes to `hoisted` and the unclaimed candidates to `unclaimed`. Returns the
/// scrollable overflow contributed by the laid-out boxes.
pub fn performOofLayout(
    tree: anytype,
    node: NodeId,
    candidates: []const OofCandidate,
    area_size: Size(f32),
    area_offset: Point(f32),
    direction: style_mod.Direction,
    claims: style_mod.ContainingBlockClaims,
    container_overflow: Point(style_mod.Overflow),
    reversed: Point(bool),
    hoisted: *std.ArrayList(NodeId),
    unclaimed: *OofCandidates,
) Error!Rect(f32) {
    const gpa = tree.allocator();
    var absolute_overflow_rect = geo.rect_zero;
    if (direction.isRtl()) {
        absolute_overflow_rect = absolute_overflow_rect.unionWith(.{ .left = 0, .right = fmax(area_size.width, 0), .top = 0, .bottom = 0 });
    }
    if (candidates.len == 0) return absolute_overflow_rect;
    const is_scroll_container = container_overflow.x.isScrollContainer() or container_overflow.y.isScrollContainer();
    const overflow_container: common.ScrollableOverflowContainer = .{
        .parent_is_scroll_container = is_scroll_container,
        .parent_size = area_size,
        .reversed = reversed,
        .padding = geo.rect_zero,
    };
    var worklist: std.ArrayList(OofCandidate) = .empty;
    defer worklist.deinit(gpa);
    for (candidates) |cand| {
        if (claims.forPosition(cand.position)) try worklist.append(gpa, cand) else try unclaimed.push(gpa, cand);
    }
    var index: usize = 0;
    while (index < worklist.items.len) {
        const candidate = worklist.items[index];
        index += 1;
        try hoisted.append(gpa, candidate.node);
        var box = try layoutOofBox(tree, candidate, area_size, area_offset, direction, container_overflow, node, null);
        defer box.surfaced.deinit(gpa);
        const location = box.layout.location;
        const final_size = box.layout.size;
        if (!box.surfaced.isEmpty()) {
            box.surfaced.translate(location);
            for (box.surfaced.slice()) |sc| {
                if (claims.forPosition(sc.position)) try worklist.append(gpa, sc) else try unclaimed.push(gpa, sc);
            }
        }
        const relative_location: Point(f32) = .{ .x = location.x - area_offset.x, .y = location.y - area_offset.y };
        absolute_overflow_rect = absolute_overflow_rect.unionWith(common.computeScrollableOverflowContribution(
            relative_location,
            final_size,
            box.layout.scrollable_overflow_rect.rect(),
            box.layout.border,
            box.overflow,
            box.contain,
            &overflow_container,
            geo.rect_zero,
        ));
    }
    return absolute_overflow_rect;
}
