//! A grid item and its intrinsic size contributions (port of
//! taffy/src/compute/grid/types/grid_item.rs).

const std = @import("std");
const geo = @import("../../geometry.zig");
const style_mod = @import("../../style.zig");
const tree_mod = @import("../../tree.zig");
const common = @import("../common.zig");
const mm = @import("../../math.zig");
const types = @import("types.zig");
const Size = geo.Size;
const Rect = geo.Rect;
const Point = geo.Point;
const Line = geo.Line;
const AbstractAxis = geo.AbstractAxis;
const fmax = geo.fmax;
const Style = style_mod.Style;
const Length = style_mod.Length;
const AlignItems = style_mod.AlignItems;
const AvailableSpace = style_mod.AvailableSpace;
const NodeId = tree_mod.NodeId;
const Error = tree_mod.Error;
const OofCandidates = tree_mod.OofCandidates;
const GridTrack = types.GridTrack;
const Oz = types.Oz;

const KnownDimensionsCacheEntry = struct { grid_area_size: Size(?f32), known_dimensions: Size(?f32) };

fn sizeOptEql(a: Size(?f32), b: Size(?f32)) bool {
    return std.meta.eql(a.width, b.width) and std.meta.eql(a.height, b.height);
}

pub const GridItem = struct {
    node: NodeId,
    source_order: u16,
    row: Line(Oz) = .{ .start = 0, .end = 0 },
    column: Line(Oz) = .{ .start = 0, .end = 0 },
    is_compressible_replaced: bool,
    is_replaced: bool,
    overflow: Point(style_mod.Overflow),
    box_sizing: style_mod.BoxSizing,
    size: Size(Length),
    min_size: Size(Length),
    max_size: Size(Length),
    aspect_ratio: ?f32,
    padding: Rect(Length),
    border: Rect(Length),
    margin: Rect(Length),
    align_self: AlignItems,
    justify_self: AlignItems,
    baseline: ?f32 = null,
    baseline_shim: f32 = 0,
    row_indexes: Line(u16) = .{ .start = 0, .end = 0 },
    column_indexes: Line(u16) = .{ .start = 0, .end = 0 },
    crosses_flexible_row: bool = false,
    crosses_flexible_column: bool = false,
    crosses_intrinsic_row: bool = false,
    crosses_intrinsic_column: bool = false,
    grid_area_size_cache: ?Size(?f32) = null,
    known_dimensions_cache: ?KnownDimensionsCacheEntry = null,
    min_content_contribution_cache: Size(?f32) = geo.size_none,
    minimum_contribution_cache: Size(?f32) = geo.size_none,
    max_content_contribution_cache: Size(?f32) = geo.size_none,
    y_position: f32 = 0,
    height: f32 = 0,
    oof_candidates: OofCandidates = .{},

    pub fn init(node: NodeId, st: *const Style, parent_align_items: AlignItems, parent_justify_items: AlignItems, source_order: u16) GridItem {
        return .{
            .node = node,
            .source_order = source_order,
            .is_compressible_replaced = st.isCompressibleReplaced(),
            .is_replaced = st.isReplaced(),
            .overflow = st.overflow,
            .box_sizing = st.box_sizing,
            .size = st.size,
            .min_size = st.min_size,
            .max_size = st.max_size,
            .aspect_ratio = st.aspect_ratio,
            .padding = st.padding,
            .border = st.border,
            .margin = st.margin,
            .align_self = st.align_self orelse parent_align_items,
            .justify_self = st.justify_self orelse parent_justify_items,
        };
    }

    pub fn hasAutoBlockMargin(self: *const GridItem) bool {
        return self.margin.top.isAuto() or self.margin.bottom.isAuto();
    }
    pub fn hasCyclicBlockSizeDependency(self: *const GridItem) bool {
        return self.size.height.usesPercentage() and (self.crosses_intrinsic_row or self.crosses_flexible_row);
    }
    pub fn participatesInBaselineAlignment(self: *const GridItem) bool {
        return self.align_self.keyword == .baseline and !self.hasAutoBlockMargin() and !self.hasCyclicBlockSizeDependency();
    }
    pub fn placement(self: *const GridItem, axis: AbstractAxis) Line(Oz) {
        return if (axis == .block_axis) self.row else self.column;
    }
    pub fn placementIndexes(self: *const GridItem, axis: AbstractAxis) Line(u16) {
        return if (axis == .block_axis) self.row_indexes else self.column_indexes;
    }
    /// The track indexes spanned (excluding the bounding gutters/lines).
    pub fn trackRange(self: *const GridItem, axis: AbstractAxis) struct { start: usize, end: usize } {
        const idx = self.placementIndexes(axis);
        return .{ .start = @as(usize, idx.start) + 1, .end = idx.end };
    }
    pub fn spannedTracks(self: *const GridItem, axis: AbstractAxis, tracks: anytype) @TypeOf(tracks) {
        const r = self.trackRange(axis);
        return tracks[r.start..r.end];
    }
    pub fn spansTrackMatching(self: *const GridItem, axis: AbstractAxis, tracks: []const GridTrack, ctx: anytype, comptime predicate: fn (@TypeOf(ctx), *const GridTrack) bool) bool {
        for (self.spannedTracks(axis, tracks)) |*t| if (predicate(ctx, t)) return true;
        return false;
    }
    pub fn span(self: *const GridItem, axis: AbstractAxis) u16 {
        return types.ozSpan(self.placement(axis));
    }
    pub fn crossesFlexibleTrack(self: *const GridItem, axis: AbstractAxis) bool {
        return if (axis == .inline_axis) self.crosses_flexible_column else self.crosses_flexible_row;
    }
    pub fn crossesIntrinsicTrack(self: *const GridItem, axis: AbstractAxis) bool {
        return if (axis == .inline_axis) self.crosses_intrinsic_column else self.crosses_intrinsic_row;
    }

    pub fn spannedTrackLimit(self: *const GridItem, axis: AbstractAxis, tracks: []const GridTrack, axis_parent_size: ?f32, c: style_mod.Calc) ?f32 {
        var sum: f32 = 0;
        for (self.spannedTracks(axis, tracks)) |t| {
            sum += t.max_track_sizing_function.definiteLimit(axis_parent_size, c) orelse return null;
        }
        return sum;
    }
    pub fn spannedFixedTrackLimit(self: *const GridItem, axis: AbstractAxis, tracks: []const GridTrack, axis_parent_size: ?f32, c: style_mod.Calc) ?f32 {
        var sum: f32 = 0;
        for (self.spannedTracks(axis, tracks)) |t| {
            sum += t.max_track_sizing_function.definiteValue(axis_parent_size, c) orelse return null;
        }
        return sum;
    }

    fn knownDimensionsCached(self: *GridItem, tree: anytype, grid_area_size: Size(?f32)) Error!Size(?f32) {
        if (self.known_dimensions_cache) |e| {
            if (sizeOptEql(e.grid_area_size, grid_area_size)) return e.known_dimensions;
        }
        const kd = try self.knownDimensions(tree, grid_area_size);
        self.known_dimensions_cache = .{ .grid_area_size = grid_area_size, .known_dimensions = kd };
        return kd;
    }

    fn isStretchAligned(self: *const GridItem, alignment: AlignItems) bool {
        return switch (alignment.keyword) {
            .stretch => true,
            .normal => !self.is_replaced,
            else => false,
        };
    }

    fn knownDimensions(self: *const GridItem, tree: anytype, grid_area_size: Size(?f32)) Error!Size(?f32) {
        const c = common.calcOf(tree);
        const margins = self.marginsAxisSumsWithBaselineShims(grid_area_size.width, c);
        const ar = self.aspect_ratio;
        const padding = style_mod.resolveRectOrZero(self.padding, grid_area_size.width, c);
        const border = style_mod.resolveRectOrZero(self.border, grid_area_size.width, c);
        const pb = padding.add(border).sumAxes();
        const bsa = if (self.box_sizing == .content_box) pb else geo.size_zero;
        const inherent = mm.maybeAdd(style_mod.resolveSize(self.size, grid_area_size, c).maybeApplyAspectRatio(ar), bsa);
        const min_size = mm.maybeMax(mm.maybeAdd(style_mod.resolveSize(self.min_size, grid_area_size, c).maybeApplyAspectRatio(ar), bsa).orElse(pb.toOptional()), pb);
        const max_size = mm.maybeAdd(style_mod.resolveSize(self.max_size, grid_area_size, c).maybeApplyAspectRatio(ar), bsa);
        const gam = mm.maybeMax(mm.maybeSub(grid_area_size, margins), geo.size_zero);

        const width: ?f32 = inherent.width orelse w: {
            if (self.size.width.isSizingKeyword()) {
                if (common.resolveSizingKeyword(self.size.width, gam.width, grid_area_size.width, c)) |r| switch (r) {
                    .exact => |v| break :w v,
                    else => {},
                };
                break :w null;
            }
            if (!self.margin.left.isAuto() and !self.margin.right.isAuto() and self.isStretchAligned(self.justify_self)) break :w gam.width;
            break :w null;
        };
        const s1 = (Size(?f32){ .width = width, .height = inherent.height }).maybeApplyAspectRatio(ar);
        const height: ?f32 = s1.height orelse h: {
            if (self.size.height.isSizingKeyword()) {
                if (common.resolveSizingKeyword(self.size.height, gam.height, grid_area_size.height, c)) |r| switch (r) {
                    .exact => |v| break :h v,
                    else => {},
                };
                break :h null;
            }
            if (!self.margin.top.isAuto() and !self.margin.bottom.isAuto() and self.isStretchAligned(self.align_self)) break :h gam.height;
            break :h null;
        };
        const s2 = (Size(?f32){ .width = s1.width, .height = height }).maybeApplyAspectRatio(ar);
        return mm.maybeClamp(s2, min_size, max_size);
    }

    pub fn gridAreaSize(self: *const GridItem, axis: AbstractAxis, axis_tracks: []const GridTrack, other_axis_tracks: []const GridTrack, available_space: Size(?f32), estimator: anytype, c: style_mod.Calc) Size(?f32) {
        var size = geo.size_none;
        size.set(axis, blk: {
            var sum: f32 = 0;
            for (self.spannedTracks(axis, axis_tracks)) |t| {
                const mn = t.min_track_sizing_function.definiteValue(available_space.get(axis), c) orelse break :blk null;
                const mx = t.max_track_sizing_function.definiteValue(available_space.get(axis), c) orelse break :blk null;
                if (mn == mx) sum += t.base_size else break :blk null;
            }
            break :blk sum;
        });
        const other = axis.other();
        size.set(other, blk: {
            var sum: f32 = 0;
            for (self.spannedTracks(other, other_axis_tracks)) |*t| {
                const v = estimator.estimate(t, available_space.get(other)) orelse break :blk null;
                sum += v + t.content_alignment_adjustment;
            }
            break :blk sum;
        });
        return size;
    }

    pub fn gridAreaSizeCached(self: *GridItem, axis: AbstractAxis, axis_tracks: []const GridTrack, other_axis_tracks: []const GridTrack, available_space: Size(?f32), estimator: anytype, c: style_mod.Calc) Size(?f32) {
        if (self.grid_area_size_cache) |s| return s;
        const s = self.gridAreaSize(axis, axis_tracks, other_axis_tracks, available_space, estimator, c);
        self.grid_area_size_cache = s;
        return s;
    }

    pub fn marginsAxisSumsWithBaselineShims(self: *const GridItem, inner_node_width: ?f32, c: style_mod.Calc) Size(f32) {
        const r: Rect(f32) = .{
            .left = self.margin.left.resolveOrZero(0, c),
            .right = self.margin.right.resolveOrZero(0, c),
            .top = self.margin.top.resolveOrZero(inner_node_width, c) + self.baseline_shim,
            .bottom = self.margin.bottom.resolveOrZero(inner_node_width, c),
        };
        return r.sumAxes();
    }

    fn contribution(self: *GridItem, axis: AbstractAxis, tree: anytype, grid_area_size: Size(?f32), available_space: Size(?f32), comptime fallback: AvailableSpace) Error!f32 {
        const kd = try self.knownDimensionsCached(tree, grid_area_size);
        if (kd.get(axis)) |s| return s;
        const minus = self.availableSpaceMinusMargins(grid_area_size, available_space, common.calcOf(tree));
        const avail: Size(AvailableSpace) = .{
            .width = if (minus.width) |w| .{ .definite = w } else fallback,
            .height = if (minus.height) |h| .{ .definite = h } else fallback,
        };
        return common.measureChildSize(tree, self.node, kd, grid_area_size, self.keywordAdjustedAvailableSpace(grid_area_size, avail, common.calcOf(tree)), .inherent_size, axis.asAbsNaive(), geo.line_false);
    }

    pub fn minContentContribution(self: *GridItem, axis: AbstractAxis, tree: anytype, grid_area_size: Size(?f32), available_space: Size(?f32)) Error!f32 {
        return self.contribution(axis, tree, grid_area_size, available_space, .min_content);
    }
    pub fn maxContentContribution(self: *GridItem, axis: AbstractAxis, tree: anytype, grid_area_size: Size(?f32), available_space: Size(?f32)) Error!f32 {
        return self.contribution(axis, tree, grid_area_size, available_space, .max_content);
    }
    pub fn minContentContributionCached(self: *GridItem, axis: AbstractAxis, tree: anytype, grid_area_size: Size(?f32), available_space: Size(?f32)) Error!f32 {
        if (self.min_content_contribution_cache.get(axis)) |v| return v;
        const v = try self.minContentContribution(axis, tree, grid_area_size, available_space);
        self.min_content_contribution_cache.set(axis, v);
        return v;
    }
    pub fn maxContentContributionCached(self: *GridItem, axis: AbstractAxis, tree: anytype, grid_area_size: Size(?f32), available_space: Size(?f32)) Error!f32 {
        if (self.max_content_contribution_cache.get(axis)) |v| return v;
        const v = try self.maxContentContribution(axis, tree, grid_area_size, available_space);
        self.max_content_contribution_cache.set(axis, v);
        return v;
    }

    fn availableSpaceMinusMargins(self: *const GridItem, grid_area_size: Size(?f32), available_space: Size(?f32), c: style_mod.Calc) Size(?f32) {
        if (available_space.width == null and available_space.height == null) return available_space;
        const margin = style_mod.resolveRectOrZero(self.margin, grid_area_size.width, c);
        return .{
            .width = if (available_space.width) |w| fmax(w - margin.horizontalAxisSum(), 0) else null,
            .height = if (available_space.height) |h| fmax(h - margin.verticalAxisSum() - self.baseline_shim, 0) else null,
        };
    }

    fn keywordAdjustedAvailableSpace(self: *const GridItem, grid_area_size: Size(?f32), available_space: Size(AvailableSpace), c: style_mod.Calc) Size(AvailableSpace) {
        if (!self.size.width.isSizingKeyword() and !self.size.height.isSizingKeyword()) return available_space;
        const margins = self.marginsAxisSumsWithBaselineShims(grid_area_size.width, c);
        var adjusted = available_space;
        for ([_]AbstractAxis{ .inline_axis, .block_axis }) |axis| {
            const size_style = self.size.get(axis);
            if (!size_style.isSizingKeyword()) continue;
            const stretch_size = mm.maybeMax(mm.maybeSub(grid_area_size.get(axis), margins.get(axis)), @as(f32, 0));
            if (common.resolveSizingKeyword(size_style, stretch_size, grid_area_size.get(axis), c)) |r| switch (r) {
                .measure => |a| adjusted.set(axis, a),
                else => {},
            };
        }
        return adjusted;
    }

    pub fn minimumContribution(self: *GridItem, tree: anytype, axis: AbstractAxis, axis_tracks: []const GridTrack, grid_area_size: Size(?f32), inner_node_size: Size(?f32)) Error!f32 {
        const c = common.calcOf(tree);
        const padding = style_mod.resolveRectOrZero(self.padding, grid_area_size.width, c);
        const border = style_mod.resolveRectOrZero(self.border, grid_area_size.width, c);
        const pb = padding.add(border).sumAxes();
        const bsa = if (self.box_sizing == .content_box) pb else geo.size_zero;
        const preferred = mm.maybeAdd(style_mod.resolveSize(self.size, grid_area_size, c).maybeApplyAspectRatio(self.aspect_ratio), bsa).get(axis);
        if (preferred) |size| {
            const min_s = self.min_size.get(axis);
            const max_s = self.max_size.get(axis);
            if (min_s.isAuto() and max_s.isAuto()) return size;
            const basis = grid_area_size.get(axis);
            const max_basis: ?f32 = if (self.is_replaced) (basis orelse 0) else basis;
            const adj = bsa.get(axis);
            const mn = min_s.maybeResolve(basis, c);
            const mx = max_s.maybeResolve(max_basis, c);
            return mm.maybeClamp(size, mm.maybeAdd(mn, adj), mm.maybeAdd(mx, adj));
        }
        const size_style = self.size.get(axis);
        if (size_style.isSizingKeyword() and !size_style.isStretch()) {
            return self.minContentContributionCached(axis, tree, grid_area_size, grid_area_size);
        }
        const zero_basis: Size(?f32) = .{ .width = grid_area_size.width orelse 0, .height = grid_area_size.height orelse 0 };
        if (mm.maybeAdd(style_mod.resolveSize(self.min_size, zero_basis, c).maybeApplyAspectRatio(self.aspect_ratio), bsa).get(axis)) |v| return v;
        const ov = if (axis == .inline_axis) self.overflow.x else self.overflow.y;
        if (ov.maybeIntoAutomaticMinSize()) |v| return v;

        const item_axis_tracks = self.spannedTracks(axis, axis_tracks);
        var spans_auto_min_track = false;
        var any_fr = false;
        for (item_axis_tracks) |t| {
            if (t.min_track_sizing_function.behavesAsAuto(inner_node_size.get(axis))) spans_auto_min_track = true;
            if (t.max_track_sizing_function.isFr()) any_fr = true;
        }
        const only_one = item_axis_tracks.len == 1;
        if (!(spans_auto_min_track and (only_one or !any_fr))) return 0;
        var minimum = try self.minContentContributionCached(axis, tree, grid_area_size, grid_area_size);
        if (self.is_compressible_replaced) {
            const sz = self.size.get(axis).maybeResolve(0, c);
            const mx = self.max_size.get(axis).maybeResolve(0, c);
            minimum = mm.maybeMin(mm.maybeMin(minimum, sz), mx);
        }
        const limit = self.spannedFixedTrackLimit(axis, axis_tracks, inner_node_size.get(axis), c);
        const margins = self.marginsAxisSumsWithBaselineShims(grid_area_size.width, c);
        const lim: ?f32 = if (limit) |l| fmax(l - margins.get(axis), pb.get(axis)) else null;
        return mm.maybeMin(minimum, lim);
    }

    pub fn minimumContributionCached(self: *GridItem, tree: anytype, axis: AbstractAxis, axis_tracks: []const GridTrack, grid_area_size: Size(?f32), inner_node_size: Size(?f32)) Error!f32 {
        if (self.minimum_contribution_cache.get(axis)) |v| return v;
        const v = try self.minimumContribution(tree, axis, axis_tracks, grid_area_size, inner_node_size);
        self.minimum_contribution_cache.set(axis, v);
        return v;
    }
};
