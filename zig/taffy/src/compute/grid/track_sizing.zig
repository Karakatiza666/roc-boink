//! The grid track sizing algorithm (port of taffy/src/compute/grid/track_sizing.rs).
//! https://www.w3.org/TR/css-grid-1/#layout-algorithm

const std = @import("std");
const geo = @import("../../geometry.zig");
const style_mod = @import("../../style.zig");
const tree_mod = @import("../../tree.zig");
const common = @import("../common.zig");
const mm = @import("../../math.zig");
const types = @import("types.zig");
const item_mod = @import("item.zig");
const Size = geo.Size;
const Line = geo.Line;
const AbstractAxis = geo.AbstractAxis;
const fmax = geo.fmax;
const fmin = geo.fmin;
const AvailableSpace = style_mod.AvailableSpace;
const AlignContent = style_mod.AlignContent;
const Calc = style_mod.Calc;
const Error = tree_mod.Error;
const GridTrack = types.GridTrack;
const GridItem = item_mod.GridItem;
const TrackCounts = types.TrackCounts;
const inf = std.math.inf(f32);

/// Estimates track sizes in the other axis (Taffy's `get_track_size_estimate` closures).
pub const Estimator = struct {
    kind: enum { definite_max, base_size },
    c: Calc,

    pub fn estimate(self: Estimator, track: *const GridTrack, parent_size: ?f32) ?f32 {
        return switch (self.kind) {
            .definite_max => track.max_track_sizing_function.definiteValue(parent_size, self.c),
            .base_size => track.base_size,
        };
    }
};

fn Measurer(comptime Tree: type) type {
    return struct {
        tree: Tree,
        other_axis_tracks: []const GridTrack,
        estimator: Estimator,
        axis: AbstractAxis,
        inner_node_size: Size(?f32),

        const M = @This();

        fn gridAreaSize(m: *const M, item: *GridItem, axis_tracks: []const GridTrack) Size(?f32) {
            return item.gridAreaSizeCached(m.axis, axis_tracks, m.other_axis_tracks, m.inner_node_size, m.estimator, common.calcOf(m.tree));
        }
        fn minContent(m: *const M, item: *GridItem, axis_tracks: []const GridTrack) Error!f32 {
            const gas = m.gridAreaSize(item, axis_tracks);
            const avail = gas.with(m.axis, null);
            const margins = item.marginsAxisSumsWithBaselineShims(avail.width, common.calcOf(m.tree));
            const v = try item.minContentContributionCached(m.axis, m.tree, gas, avail);
            return v + margins.get(m.axis);
        }
        fn maxContent(m: *const M, item: *GridItem, axis_tracks: []const GridTrack) Error!f32 {
            const gas = m.gridAreaSize(item, axis_tracks);
            const avail = gas.with(m.axis, null);
            const margins = item.marginsAxisSumsWithBaselineShims(avail.width, common.calcOf(m.tree));
            const v = try item.maxContentContributionCached(m.axis, m.tree, gas, avail);
            return v + margins.get(m.axis);
        }
        fn minimum(m: *const M, item: *GridItem, axis_tracks: []const GridTrack) Error!f32 {
            const gas = m.gridAreaSize(item, axis_tracks);
            const avail = gas.with(m.axis, null);
            const margins = item.marginsAxisSumsWithBaselineShims(avail.width, common.calcOf(m.tree));
            const v = try item.minimumContributionCached(m.tree, m.axis, axis_tracks, gas, m.inner_node_size);
            return v + margins.get(m.axis);
        }
    };
}

pub fn computeAlignmentGutterAdjustment(alignment: AlignContent, axis_inner_node_size: ?f32, estimator: Estimator, tracks: []const GridTrack) f32 {
    if (tracks.len <= 1) return 0;
    const outer: u32 = switch (alignment.keyword) {
        .start, .flex_start, .end, .flex_end, .center => 1,
        .normal, .stretch, .space_between => 0,
        .space_around, .space_evenly => 1,
    };
    const inner: u32 = switch (alignment.keyword) {
        .flex_start, .start, .flex_end, .end, .center, .normal, .stretch => 0,
        .space_between => 1,
        .space_around => 2,
        .space_evenly => 1,
    };
    if (inner == 0) return 0;
    if (axis_inner_node_size) |size| {
        var sum: ?f32 = 0;
        for (tracks) |*t| {
            if (estimator.estimate(t, size)) |v| {
                if (sum) |s| sum = s + v;
            } else sum = null;
        }
        const free_space = if (sum) |s| fmax(0, size - s) else 0;
        const weighted: usize = ((tracks.len - 3) / 2) * inner + 2 * outer;
        return (free_space / @as(f32, @floatFromInt(weighted))) * @as(f32, @floatFromInt(inner));
    }
    return 0;
}

pub fn resolveItemTrackIndexes(items: []GridItem, column_counts: TrackCounts, row_counts: TrackCounts) void {
    for (items) |*item| {
        item.column_indexes = .{ .start = @intCast(column_counts.trackVecIndex(item.column.start)), .end = @intCast(column_counts.trackVecIndex(item.column.end)) };
        item.row_indexes = .{ .start = @intCast(row_counts.trackVecIndex(item.row.start)), .end = @intCast(row_counts.trackVecIndex(item.row.end)) };
    }
}

pub fn determineIfItemCrossesFlexibleOrIntrinsicTracks(items: []GridItem, columns: []const GridTrack, rows: []const GridTrack) void {
    for (items) |*item| {
        item.crosses_flexible_column = false;
        item.crosses_intrinsic_column = false;
        item.crosses_flexible_row = false;
        item.crosses_intrinsic_row = false;
        for (item.spannedTracks(.inline_axis, columns)) |*t| {
            if (t.isFlexible()) item.crosses_flexible_column = true;
            if (t.hasIntrinsicSizingFunction()) item.crosses_intrinsic_column = true;
        }
        for (item.spannedTracks(.block_axis, rows)) |*t| {
            if (t.isFlexible()) item.crosses_flexible_row = true;
            if (t.hasIntrinsicSizingFunction()) item.crosses_intrinsic_row = true;
        }
    }
}

fn sumBaseSizes(tracks: []const GridTrack) f32 {
    var s: f32 = 0;
    for (tracks) |t| s += t.base_size;
    return s;
}

pub fn trackSizingAlgorithm(
    tree: anytype,
    axis: AbstractAxis,
    axis_min_size: ?f32,
    axis_max_size: ?f32,
    axis_alignment: AlignContent,
    other_axis_alignment: AlignContent,
    available_grid_space: Size(AvailableSpace),
    inner_node_size: Size(?f32),
    axis_tracks: []GridTrack,
    other_axis_tracks: []GridTrack,
    items: []GridItem,
    estimator: Estimator,
    has_baseline_aligned_item: bool,
) Error!void {
    const c = common.calcOf(tree);
    const percentage_basis = inner_node_size.get(axis) orelse axis_min_size;
    initializeTrackSizes(axis_tracks, percentage_basis, c);
    const axis_inner_node_size = inner_node_size.get(axis);
    for (axis_tracks) |*t| t.resolveFitContentLimit(axis_inner_node_size, c);
    if (has_baseline_aligned_item) try resolveItemBaselines(tree, axis, items, inner_node_size);

    var all_final = true;
    for (axis_tracks) |t| {
        if (!(t.base_size == t.growth_limit and t.min_track_sizing_function.definiteValue(percentage_basis, c) != null)) {
            all_final = false;
            break;
        }
    }
    if (all_final) return;

    const gutter_adjustment = computeAlignmentGutterAdjustment(other_axis_alignment, inner_node_size.get(axis.other()), estimator, other_axis_tracks);
    if (other_axis_tracks.len > 3) {
        var i: usize = 2;
        while (i < other_axis_tracks.len) : (i += 2) other_axis_tracks[i].content_alignment_adjustment = gutter_adjustment;
    }

    try resolveIntrinsicTrackSizes(tree, axis, axis_tracks, other_axis_tracks, items, available_grid_space.get(axis), inner_node_size, estimator);
    maximiseTracks(axis_tracks, available_grid_space.get(axis));

    const expansion_space: AvailableSpace = if (inner_node_size.get(axis)) |s|
        .{ .definite = s }
    else switch (available_grid_space.get(axis)) {
        .min_content => if (axis == .inline_axis) .min_content else .max_content,
        else => .max_content,
    };
    try expandFlexibleTracks(tree, axis, axis_tracks, other_axis_tracks, items, axis_min_size, axis_max_size, expansion_space, inner_node_size, estimator);
    if (axis_alignment.eql(.stretch)) stretchAutoTracks(axis_tracks, axis_min_size, expansion_space);
}

const ContributionType = enum { minimum, maximum };

fn flushPlannedBaseSizeIncreases(tracks: []GridTrack) void {
    for (tracks) |*t| {
        t.base_size += t.base_size_planned_increase;
        t.base_size_planned_increase = 0;
    }
}

fn flushPlannedGrowthLimitIncreases(tracks: []GridTrack, set_infinitely_growable: bool) void {
    for (tracks) |*t| {
        if (t.growth_limit_planned_increase > 0) {
            t.growth_limit = if (t.growth_limit == inf) t.base_size + t.growth_limit_planned_increase else t.growth_limit + t.growth_limit_planned_increase;
            t.infinitely_growable = set_infinitely_growable;
        } else {
            t.infinitely_growable = false;
        }
        t.growth_limit_planned_increase = 0;
    }
}

fn initializeTrackSizes(tracks: []GridTrack, axis_inner_node_size: ?f32, c: Calc) void {
    for (tracks) |*t| {
        t.base_size = t.min_track_sizing_function.definiteValue(axis_inner_node_size, c) orelse 0;
        t.growth_limit = t.max_track_sizing_function.definiteValue(axis_inner_node_size, c) orelse inf;
        if (t.growth_limit < t.base_size) t.growth_limit = t.base_size;
    }
}

fn resolveItemBaselines(tree: anytype, axis: AbstractAxis, items_in: []GridItem, inner_node_size: Size(?f32)) Error!void {
    const gpa = tree.allocator();
    const c = common.calcOf(tree);
    const other = axis.other();
    const items = try gpa.alloc(*GridItem, items_in.len);
    defer gpa.free(items);
    for (items_in, items) |*it, *p| p.* = it;
    const Ctx = struct {
        other: AbstractAxis,
        fn lt(ctx: @This(), a: *GridItem, b: *GridItem) bool {
            return a.placement(ctx.other).start < b.placement(ctx.other).start;
        }
    };
    std.mem.sort(*GridItem, items, Ctx{ .other = other }, Ctx.lt);

    var rest: []*GridItem = items;
    while (rest.len > 0) {
        const current_row = rest[0].placement(other).start;
        var n: usize = 0;
        while (n < rest.len and rest[n].placement(other).start == current_row) n += 1;
        const row_items = rest[0..n];
        rest = rest[n..];
        var count: usize = 0;
        for (row_items) |it| {
            if (it.participatesInBaselineAlignment()) count += 1;
        }
        if (count <= 1) continue;
        for (row_items) |it| {
            if (!it.participatesInBaselineAlignment()) continue;
            var out = try common.performChildLayout(tree, it.node, geo.size_none, inner_node_size, style_mod.available_min_content, .inherent_size, geo.line_false);
            defer out.deinit(gpa);
            const height = out.size.height;
            it.baseline = common.childFirstBaseline(out.baselines.first, height, it.overflow.y) orelse height;
        }
        var row_max: ?f32 = null;
        for (row_items) |it| {
            if (!it.participatesInBaselineAlignment()) continue;
            const v = (it.baseline orelse 0) + it.margin.top.resolveOrZero(inner_node_size.width, c);
            row_max = if (row_max) |m| @max(m, v) else v;
        }
        for (row_items) |it| {
            if (it.participatesInBaselineAlignment()) {
                it.baseline_shim = row_max.? - ((it.baseline orelse 0) + it.margin.top.resolveOrZero(inner_node_size.width, c));
                it.known_dimensions_cache = null;
            }
        }
    }
}

fn crossedFlexFactorSum(tracks: []const GridTrack) f32 {
    var s: f32 = 0;
    for (tracks) |*t| {
        if (t.isFlexible()) s += t.flexFactor();
    }
    return s;
}

fn inflexibleSizes(tracks: []const GridTrack) f32 {
    var s: f32 = 0;
    for (tracks) |*t| {
        if (!t.isFlexible()) s += t.base_size;
    }
    return s;
}

/// Track predicates used by the intrinsic sizing steps.
const Pred = enum {
    intrinsic_min, // min function has no definite value
    min_or_max_content_min,
    auto_min, // auto min and not min-content max
    max_content_min,
    auto_or_max_content_min,
    intrinsic_max, // max function has no definite value
    max_content_max,
};

const PredCtx = struct {
    pred: Pred,
    basis: ?f32,
    c: Calc,

    fn check(ctx: PredCtx, t: *const GridTrack) bool {
        return switch (ctx.pred) {
            .intrinsic_min => t.min_track_sizing_function.definiteValue(ctx.basis, ctx.c) == null,
            .min_or_max_content_min => t.min_track_sizing_function.isMinOrMaxContent(),
            .auto_min => t.min_track_sizing_function.isAuto() and !t.max_track_sizing_function.isMinContent(),
            .max_content_min => t.min_track_sizing_function.isMaxContent(),
            .auto_or_max_content_min => (t.min_track_sizing_function.isAuto() and !t.max_track_sizing_function.isMinContent()) or t.min_track_sizing_function.isMaxContent(),
            .intrinsic_max => !t.max_track_sizing_function.hasDefiniteValue(ctx.basis),
            .max_content_max => t.max_track_sizing_function.isMaxContentAlike() or (t.max_track_sizing_function.usesPercentage() and ctx.basis == null),
        };
    }
};

const LimitKind = enum { growth_limit, fit_content_limited_growth_limit, infinity };

fn resolveIntrinsicTrackSizes(
    tree: anytype,
    axis: AbstractAxis,
    axis_tracks: []GridTrack,
    other_axis_tracks: []const GridTrack,
    items_in: []GridItem,
    axis_available_grid_space: AvailableSpace,
    inner_node_size: Size(?f32),
    estimator: Estimator,
) Error!void {
    const gpa = tree.allocator();
    const c = common.calcOf(tree);
    // Partition: non-flex items in order at the front, flex items at the back in reverse order.
    const items = try gpa.alloc(*GridItem, items_in.len);
    defer gpa.free(items);
    var front: usize = 0;
    var back: usize = 0;
    var needs_sort = false;
    for (items_in) |*it| {
        if (it.crossesFlexibleTrack(axis)) {
            items[items.len - back - 1] = it;
            back += 1;
        } else {
            if (it.span(axis) > 1) needs_sort = true;
            items[front] = it;
            front += 1;
        }
    }
    if (needs_sort) {
        const Ctx = struct {
            axis: AbstractAxis,
            fn lt(ctx: @This(), a: *GridItem, b: *GridItem) bool {
                return a.span(ctx.axis) < b.span(ctx.axis);
            }
        };
        std.mem.sort(*GridItem, items[0..front], Ctx{ .axis = axis }, Ctx.lt);
    }

    const axis_inner_node_size = inner_node_size.get(axis);
    const m: Measurer(@TypeOf(tree)) = .{ .tree = tree, .other_axis_tracks = other_axis_tracks, .estimator = estimator, .axis = axis, .inner_node_size = inner_node_size };

    var index_offset: usize = 0;
    var current_is_flex = false;
    while (!current_is_flex and index_offset < items.len) {
        // ItemBatcher::next
        const first = items[index_offset];
        const current_span = first.span(axis);
        current_is_flex = first.crossesFlexibleTrack(axis);
        var next_offset: usize = items.len;
        if (!current_is_flex) {
            for (items, 0..) |it, i| {
                if (it.crossesFlexibleTrack(axis) or it.span(axis) > current_span) {
                    next_offset = i;
                    break;
                }
            }
        }
        const batch = items[index_offset..next_offset];
        index_offset = next_offset;
        const is_flex = current_is_flex;

        const batch_span = types.ozSpan(batch[0].placement(axis));
        if (!is_flex and batch_span == 1) {
            for (batch) |item| {
                const track_index: usize = @as(usize, item.placementIndexes(axis).start) + 1;
                const track = &axis_tracks[track_index];
                const min_f = track.min_track_sizing_function;
                const new_base: f32 = if (min_f.tag == .min_content)
                    fmax(track.base_size, try m.minContent(item, axis_tracks))
                else if (min_f.tag == .max_content)
                    fmax(track.base_size, try m.maxContent(item, axis_tracks))
                else if (min_f.behavesAsAuto(axis_inner_node_size)) blk: {
                    const scroll = overflowGet(item, axis).isScrollContainer();
                    const space: f32 = if (axis_available_grid_space != .definite and !scroll) s: {
                        const minimum = try m.minimum(item, axis_tracks);
                        const min_content = try m.minContent(item, axis_tracks);
                        const limit = track.max_track_sizing_function.definiteLimit(axis_inner_node_size, c);
                        break :s fmax(mm.maybeMin(min_content, limit), minimum);
                    } else try m.minimum(item, axis_tracks);
                    break :blk fmax(track.base_size, space);
                } else track.base_size;
                axis_tracks[track_index].base_size = new_base;

                const t2 = &axis_tracks[track_index];
                const max_f = t2.max_track_sizing_function;
                const fit_limit = t2.fit_content_limit;
                const min_content: ?f32 = if (t2.hasIntrinsicSizingFunction()) try m.minContent(item, axis_tracks) else null;
                const planned: ?f32 = if (max_f.isFitContent()) p: {
                    const maxc = fmin(try m.maxContent(item, axis_tracks), fit_limit);
                    if (min_content) |mc| {
                        if (!overflowGet(item, axis).isScrollContainer()) break :p fmax(mc, maxc);
                    }
                    break :p maxc;
                } else if (max_f.isMaxContentAlike() or (max_f.usesPercentage() and axis_inner_node_size == null))
                    try m.maxContent(item, axis_tracks)
                else if (max_f.isIntrinsic())
                    min_content
                else
                    null;
                if (planned) |p| {
                    const t3 = &axis_tracks[track_index];
                    t3.growth_limit_planned_increase = fmax(t3.growth_limit_planned_increase, p);
                }
            }
            for (axis_tracks) |*t| {
                if (t.growth_limit_planned_increase > 0) {
                    t.growth_limit = if (t.growth_limit == inf) t.growth_limit_planned_increase else fmax(t.growth_limit, t.growth_limit_planned_increase);
                }
                t.infinitely_growable = false;
                t.growth_limit_planned_increase = 0;
                if (t.growth_limit < t.base_size) t.growth_limit = t.base_size;
            }
            continue;
        }

        // 1. Intrinsic minimums
        for (batch) |item| {
            if (!item.crossesIntrinsicTrack(axis)) continue;
            const scroll = overflowGet(item, axis).isScrollContainer();
            const space: f32 = if (axis_available_grid_space != .definite and !scroll) s: {
                const minimum = try m.minimum(item, axis_tracks);
                const min_content = try m.minContent(item, axis_tracks);
                const limit = item.spannedTrackLimit(axis, axis_tracks, axis_inner_node_size, c);
                const limited = fmax(mm.maybeMin(min_content, limit), minimum);
                if (is_flex) {
                    const spanned = item.spannedTracks(axis, @as([]const GridTrack, axis_tracks));
                    const inflex = inflexibleSizes(spanned);
                    const scale = fmin(crossedFlexFactorSum(spanned), 1);
                    const excess = fmax(limited - inflex, 0);
                    break :s fmax(minimum, inflex + excess * scale);
                }
                break :s limited;
            } else try m.minimum(item, axis_tracks);
            const tracks = item.spannedTracks(axis, axis_tracks);
            if (space > 0) {
                const pred: PredCtx = .{ .pred = .intrinsic_min, .basis = axis_inner_node_size, .c = c };
                distributeItemSpaceToBaseSize(is_flex, space, tracks, pred, if (scroll) .fit_content_limited_growth_limit else .growth_limit, .minimum);
            }
        }
        flushPlannedBaseSizeIncreases(axis_tracks);

        // 2. Content-based minimums
        {
            const pred: PredCtx = .{ .pred = .min_or_max_content_min, .basis = axis_inner_node_size, .c = c };
            for (batch) |item| {
                if (!item.spansTrackMatching(axis, axis_tracks, pred, PredCtx.check)) continue;
                const space = try m.minContent(item, axis_tracks);
                const tracks = item.spannedTracks(axis, axis_tracks);
                if (space > 0) {
                    const scroll = overflowGet(item, axis).isScrollContainer();
                    distributeItemSpaceToBaseSize(is_flex, space, tracks, pred, if (scroll) .fit_content_limited_growth_limit else .growth_limit, .minimum);
                }
            }
            flushPlannedBaseSizeIncreases(axis_tracks);
        }

        // 3. Max-content minimums
        if (axis_available_grid_space == .max_content) {
            const either: PredCtx = .{ .pred = .auto_or_max_content_min, .basis = axis_inner_node_size, .c = c };
            const maxc_pred: PredCtx = .{ .pred = .max_content_min, .basis = axis_inner_node_size, .c = c };
            const auto_pred: PredCtx = .{ .pred = .auto_min, .basis = axis_inner_node_size, .c = c };
            for (batch) |item| {
                if (!item.spansTrackMatching(axis, axis_tracks, either, PredCtx.check)) continue;
                const max_content = try m.maxContent(item, axis_tracks);
                const limit = item.spannedTrackLimit(axis, axis_tracks, axis_inner_node_size, c);
                var space = mm.maybeMin(max_content, limit);
                if (is_flex) {
                    const spanned = item.spannedTracks(axis, @as([]const GridTrack, axis_tracks));
                    const inflex = inflexibleSizes(spanned);
                    const scale = fmin(crossedFlexFactorSum(spanned), 1);
                    space = inflex + fmax(space - inflex, 0) * scale;
                }
                const tracks = item.spannedTracks(axis, axis_tracks);
                if (space > 0) {
                    var any_maxc = false;
                    for (tracks) |*t| {
                        if (maxc_pred.check(t)) any_maxc = true;
                    }
                    if (any_maxc) {
                        distributeItemSpaceToBaseSize(is_flex, space, tracks, maxc_pred, .infinity, .maximum);
                    } else {
                        distributeItemSpaceToBaseSize(is_flex, space, tracks, auto_pred, .fit_content_limited_growth_limit, .maximum);
                    }
                }
            }
            flushPlannedBaseSizeIncreases(axis_tracks);
        }

        // In all cases: max-content min track functions
        {
            const pred: PredCtx = .{ .pred = .max_content_min, .basis = axis_inner_node_size, .c = c };
            for (batch) |item| {
                if (!item.spansTrackMatching(axis, axis_tracks, pred, PredCtx.check)) continue;
                const space = try m.maxContent(item, axis_tracks);
                const tracks = item.spannedTracks(axis, axis_tracks);
                if (space > 0) distributeItemSpaceToBaseSize(is_flex, space, tracks, pred, .growth_limit, .maximum);
            }
            flushPlannedBaseSizeIncreases(axis_tracks);
        }

        // 4.
        for (axis_tracks) |*t| {
            if (t.growth_limit < t.base_size) t.growth_limit = t.base_size;
        }

        if (!is_flex) {
            // 5. Intrinsic maximums
            const pred: PredCtx = .{ .pred = .intrinsic_max, .basis = axis_inner_node_size, .c = c };
            for (batch) |item| {
                if (!item.spansTrackMatching(axis, axis_tracks, pred, PredCtx.check)) continue;
                const space = try m.minContent(item, axis_tracks);
                const tracks = item.spannedTracks(axis, axis_tracks);
                if (space > 0) distributeItemSpaceToGrowthLimit(space, tracks, pred);
            }
            flushPlannedGrowthLimitIncreases(axis_tracks, true);
            // 6. Max-content maximums
            const pred2: PredCtx = .{ .pred = .max_content_max, .basis = axis_inner_node_size, .c = c };
            for (batch) |item| {
                if (!item.spansTrackMatching(axis, axis_tracks, pred2, PredCtx.check)) continue;
                const space = try m.maxContent(item, axis_tracks);
                const tracks = item.spannedTracks(axis, axis_tracks);
                if (space > 0) distributeItemSpaceToGrowthLimit(space, tracks, pred2);
            }
            flushPlannedGrowthLimitIncreases(axis_tracks, false);
        }
    }

    for (axis_tracks) |*t| {
        if (t.growth_limit == inf) t.growth_limit = t.base_size;
    }
}

fn overflowGet(item: *const GridItem, axis: AbstractAxis) style_mod.Overflow {
    return if (axis == .inline_axis) item.overflow.x else item.overflow.y;
}

// ---------------------------------------------------------------- space distribution

const Property = enum { base_size, growth_limit_or_base_size };
const Limit = enum { growth_limit, fit_content_limited_growth_limit, infinity, fit_content_limit };
const Proportion = enum { one, flex_factor };
const Filter = enum { all, intrinsic_max, max_or_fit_content_max };

/// The parameters of one `distribute_space_up_to_limits` call.
const Dist = struct {
    pred: ?PredCtx, // null: every track
    flex_only: bool = false,
    extra_filter: Filter = .all,
    growable_only: bool = false,
    proportion: Proportion = .one,
    property: Property,
    limit: Limit,

    fn affected(d: Dist, t: *const GridTrack) bool {
        if (d.flex_only and !t.isFlexible()) return false;
        if (d.pred) |p| {
            if (!p.check(t)) return false;
        }
        switch (d.extra_filter) {
            .all => {},
            .intrinsic_max => if (!t.max_track_sizing_function.isIntrinsic()) return false,
            .max_or_fit_content_max => if (!t.max_track_sizing_function.isMaxOrFitContent()) return false,
        }
        if (d.growable_only and !(t.infinitely_growable or t.growth_limit == inf)) return false;
        return true;
    }
    fn prop(d: Dist, t: *const GridTrack) f32 {
        return switch (d.property) {
            .base_size => t.base_size,
            .growth_limit_or_base_size => if (t.growth_limit == inf) t.base_size else t.growth_limit,
        };
    }
    fn lim(d: Dist, t: *const GridTrack) f32 {
        return switch (d.limit) {
            .growth_limit => t.growth_limit,
            .fit_content_limited_growth_limit => t.fitContentLimitedGrowthLimit(),
            .infinity => inf,
            .fit_content_limit => t.fit_content_limit,
        };
    }
    fn proportion_of(d: Dist, t: *const GridTrack) f32 {
        return if (d.proportion == .flex_factor) t.flexFactor() else 1;
    }
};

fn distributeItemSpaceToBaseSize(is_flex: bool, space: f32, tracks: []GridTrack, pred: PredCtx, limit: LimitKind, kind: ContributionType) void {
    const lim: Limit = switch (limit) {
        .growth_limit => .growth_limit,
        .fit_content_limited_growth_limit => .fit_content_limited_growth_limit,
        .infinity => .infinity,
    };
    if (is_flex) {
        var sum: f32 = 0;
        for (tracks) |*t| {
            if (t.isFlexible() and pred.check(t)) sum += t.flexFactor();
        }
        distributeBaseInner(space, tracks, .{ .pred = pred, .flex_only = true, .proportion = if (sum > 0) .flex_factor else .one, .property = .base_size, .limit = lim }, kind);
    } else {
        distributeBaseInner(space, tracks, .{ .pred = pred, .property = .base_size, .limit = lim }, kind);
    }
}

fn distributeBaseInner(space: f32, tracks: []GridTrack, d: Dist, kind: ContributionType) void {
    var any = false;
    for (tracks) |*t| {
        if (d.affected(t)) any = true;
    }
    if (space == 0 or !any) return;
    const extra_space = fmax(0, space - sumBaseSizes(tracks));
    const remaining = distributeSpaceUpToLimits(extra_space, tracks, d);
    if (remaining > 0.000001) {
        var d2 = d;
        d2.extra_filter = if (kind == .minimum) .intrinsic_max else .max_or_fit_content_max;
        var count: usize = 0;
        for (tracks) |*t| {
            if (d2.affected(t)) count += 1;
        }
        if (count == 0) d2.extra_filter = .all;
        d2.limit = .fit_content_limit;
        _ = distributeSpaceUpToLimits(remaining, tracks, d2);
    }
    for (tracks) |*t| {
        if (t.item_incurred_increase > t.base_size_planned_increase) t.base_size_planned_increase = t.item_incurred_increase;
        t.item_incurred_increase = 0;
    }
}

fn distributeItemSpaceToGrowthLimit(space: f32, tracks: []GridTrack, pred: PredCtx) void {
    var any = false;
    for (tracks) |*t| {
        if (pred.check(t)) any = true;
    }
    if (space == 0 or !any) return;
    var sizes: f32 = 0;
    for (tracks) |t| sizes += if (t.growth_limit == inf) t.base_size else t.growth_limit;
    const extra_space = fmax(0, space - sizes);
    const remaining = distributeSpaceUpToLimits(extra_space, tracks, .{ .pred = pred, .growable_only = true, .property = .growth_limit_or_base_size, .limit = .fit_content_limit });
    if (remaining > 0) {
        _ = distributeSpaceUpToLimits(remaining, tracks, .{ .pred = pred, .property = .growth_limit_or_base_size, .limit = .fit_content_limit });
    }
    for (tracks) |*t| {
        if (t.item_incurred_increase > t.growth_limit_planned_increase) t.growth_limit_planned_increase = t.item_incurred_increase;
        t.item_incurred_increase = 0;
    }
}

fn maximiseTracks(tracks: []GridTrack, axis_available_grid_space: AvailableSpace) void {
    const free_space = axis_available_grid_space.computeFreeSpace(sumBaseSizes(tracks));
    if (free_space == inf) {
        for (tracks) |*t| t.base_size = t.growth_limit;
    } else if (free_space > 0) {
        _ = distributeSpaceUpToLimits(free_space, tracks, .{ .pred = null, .property = .base_size, .limit = .fit_content_limited_growth_limit });
        for (tracks) |*t| {
            t.base_size += t.item_incurred_increase;
            t.item_incurred_increase = 0;
        }
    }
}

fn expandFlexibleTracks(
    tree: anytype,
    axis: AbstractAxis,
    axis_tracks: []GridTrack,
    other_axis_tracks: []const GridTrack,
    items: []GridItem,
    axis_min_size: ?f32,
    axis_max_size: ?f32,
    expansion_space: AvailableSpace,
    inner_node_size: Size(?f32),
    estimator: Estimator,
) Error!void {
    const m: Measurer(@TypeOf(tree)) = .{ .tree = tree, .other_axis_tracks = other_axis_tracks, .estimator = estimator, .axis = axis, .inner_node_size = inner_node_size };
    const flex_fraction: f32 = switch (expansion_space) {
        .definite => |available| blk: {
            const free_space = available - sumBaseSizes(axis_tracks);
            break :blk if (free_space <= 0) 0 else findSizeOfFr(axis_tracks, available);
        },
        .min_content => 0,
        .max_content => blk: {
            var a: f32 = 0;
            var a_any = false;
            for (axis_tracks) |*t| {
                if (!t.max_track_sizing_function.isFr()) continue;
                const ff = t.flexFactor();
                const v = if (ff > 1) t.base_size / ff else t.base_size;
                a = if (a_any) totalMax(a, v) else v;
                a_any = true;
            }
            var b: f32 = 0;
            var b_any = false;
            for (items) |*item| {
                if (!item.crossesFlexibleTrack(axis)) continue;
                const maxc = try m.maxContent(item, axis_tracks);
                const v = findSizeOfFr(item.spannedTracks(axis, @as([]const GridTrack, axis_tracks)), maxc);
                b = if (b_any) totalMax(b, v) else v;
                b_any = true;
            }
            const ff = fmax(a, b);
            var hypothetical: f32 = 0;
            for (axis_tracks) |*t| {
                hypothetical += if (t.max_track_sizing_function.isFr()) fmax(t.base_size, t.flexFactor() * ff) else t.base_size;
            }
            const mn = axis_min_size orelse 0;
            const mx = axis_max_size orelse inf;
            if (hypothetical < mn) break :blk findSizeOfFr(axis_tracks, mn);
            if (hypothetical > mx) break :blk findSizeOfFr(axis_tracks, mx);
            break :blk ff;
        },
    };
    for (axis_tracks) |*t| {
        if (t.max_track_sizing_function.isFr()) t.base_size = fmax(t.base_size, t.flexFactor() * flex_fraction);
    }
}

/// `max_by(total_cmp)` for two values.
fn totalMax(a: f32, b: f32) f32 {
    return if (std.math.order(b, a) == .lt) a else b;
}

fn findSizeOfFr(tracks: []const GridTrack, space_to_fill: f32) f32 {
    if (space_to_fill == 0) return 0;
    var hypothetical: f32 = inf;
    var prev: f32 = undefined;
    var iter: usize = 0;
    while (iter < tracks.len + 1) : (iter += 1) {
        var used: f32 = 0;
        var naive_sum: f32 = 0;
        for (tracks) |*t| {
            if (t.max_track_sizing_function.isFr() and t.flexFactor() * hypothetical >= t.base_size) {
                naive_sum += t.flexFactor();
            } else used += t.base_size;
        }
        const leftover = space_to_fill - used;
        const ff = fmax(naive_sum, 1);
        prev = hypothetical;
        hypothetical = leftover / ff;
        var valid = true;
        for (tracks) |*t| {
            if (t.max_track_sizing_function.isFr()) {
                const f = t.flexFactor();
                if (!(f * hypothetical >= t.base_size or f * prev < t.base_size)) {
                    valid = false;
                    break;
                }
            }
        }
        if (valid) break;
    }
    return hypothetical;
}

fn stretchAutoTracks(tracks: []GridTrack, axis_min_size: ?f32, expansion_space: AvailableSpace) void {
    var n: usize = 0;
    for (tracks) |*t| {
        if (t.max_track_sizing_function.isAuto()) n += 1;
    }
    if (n == 0) return;
    const used = sumBaseSizes(tracks);
    const free_space = if (expansion_space.isDefinite()) expansion_space.computeFreeSpace(used) else if (axis_min_size) |s| s - used else 0;
    if (free_space > 0) {
        const per = free_space / @as(f32, @floatFromInt(n));
        for (tracks) |*t| {
            if (t.max_track_sizing_function.isAuto()) t.base_size += per;
        }
    }
}

fn distributeSpaceUpToLimits(space_in: f32, tracks: []GridTrack, d: Dist) f32 {
    const threshold: f32 = 0.01;
    var space = space_in;
    var iter: usize = 0;
    while (iter < tracks.len + 1) : (iter += 1) {
        if (space <= threshold) break;
        var proportion_sum: f32 = 0;
        var min_increase: ?f32 = null;
        for (tracks) |*t| {
            if (!(d.prop(t) + t.item_incurred_increase < d.lim(t))) continue;
            if (!d.affected(t)) continue;
            proportion_sum += d.proportion_of(t);
        }
        if (proportion_sum == 0) break;
        for (tracks) |*t| {
            if (!(d.prop(t) + t.item_incurred_increase < d.lim(t))) continue;
            if (!d.affected(t)) continue;
            const v = (d.lim(t) - d.prop(t) - t.item_incurred_increase) / d.proportion_of(t);
            min_increase = if (min_increase) |cur| (if (std.math.order(v, cur) == .lt) v else cur) else v;
        }
        const step = fmin(min_increase.?, space / proportion_sum);
        for (tracks) |*t| {
            if (!d.affected(t)) continue;
            const increase = step * d.proportion_of(t);
            if (increase > 0 and d.prop(t) + t.item_incurred_increase + increase <= d.lim(t) + threshold) {
                t.item_incurred_increase += increase;
                space -= increase;
            }
        }
    }
    return space;
}
