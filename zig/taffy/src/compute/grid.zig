//! CSS Grid layout (port of taffy/src/compute/grid/mod.rs).
//! https://www.w3.org/TR/css-grid-1/#layout-algorithm

const std = @import("std");
const Allocator = std.mem.Allocator;
const geo = @import("../geometry.zig");
const style_mod = @import("../style.zig");
const tree_mod = @import("../tree.zig");
const common = @import("common.zig");
const mm = @import("../math.zig");
pub const types = @import("grid/types.zig");
pub const named = @import("grid/named.zig");
pub const placement = @import("grid/placement.zig");
pub const item_mod = @import("grid/item.zig");
pub const track_sizing = @import("grid/track_sizing.zig");
pub const alignment = @import("grid/alignment.zig");
const Size = geo.Size;
const Rect = geo.Rect;
const Point = geo.Point;
const Line = geo.Line;
const fmax = geo.fmax;
const fmin = geo.fmin;
const AvailableSpace = style_mod.AvailableSpace;
const Style = style_mod.Style;
const AlignContent = style_mod.AlignContent;
const AlignItems = style_mod.AlignItems;
const Direction = style_mod.Direction;
const GridPlacement = style_mod.GridPlacement;
const NodeId = tree_mod.NodeId;
const Error = tree_mod.Error;
const Layout = tree_mod.Layout;
const LayoutInput = tree_mod.LayoutInput;
const LayoutOutput = tree_mod.LayoutOutput;
const OofCandidates = tree_mod.OofCandidates;
const GridTrack = types.GridTrack;
const TrackCounts = types.TrackCounts;
const GridItem = item_mod.GridItem;
const GridLineNames = named.GridLineNames;
const GridAreasMap = named.GridAreasMap;

fn setDetailed(tree: anytype, node: NodeId, info: DetailedGridInfo) void {
    const T = @typeInfo(@TypeOf(tree)).pointer.child;
    if (comptime @hasDecl(T, "setDetailedGridInfo")) {
        tree.setDetailedGridInfo(node, info);
    } else {
        var i = info;
        i.deinit(tree.allocator());
    }
}

/// The grid info of a laid-out grid container (Taffy's `DetailedGridInfo`): track positions,
/// line names, item areas. Owned by the tree; `deinit` with the tree's allocator. Line names
/// borrow the strings of the container's `Style`.
pub const DetailedGridInfo = struct {
    rows: DetailedGridTracksInfo,
    columns: DetailedGridTracksInfo,
    items: std.ArrayList(DetailedGridItemsInfo) = .empty,
    areas: GridAreasMap = .empty,

    pub fn deinit(self: *DetailedGridInfo, gpa: Allocator) void {
        self.rows.deinit(gpa);
        self.columns.deinit(gpa);
        self.items.deinit(gpa);
        self.areas.deinit(gpa);
    }

    /// The grid area of an absolutely positioned box whose containing block is this grid.
    pub fn resolveAbsoluteGridArea(self: *const DetailedGridInfo, grid_row: Line(GridPlacement), grid_column: Line(GridPlacement), direction: Direction, padding_box: Rect(f32)) Rect(f32) {
        const cols = self.columns.resolveAbsoluteGridAxis(grid_column, &self.areas, .column, padding_box.left, padding_box.right, direction.isRtl());
        const rows = self.rows.resolveAbsoluteGridAxis(grid_row, &self.areas, .row, padding_box.top, padding_box.bottom, false);
        return .{ .left = cols.start, .right = cols.end, .top = rows.start, .bottom = rows.end };
    }

    /// `grid-template-rows` resolved value, e.g. `[a] 10px 20px` (caller frees).
    pub fn gridTemplateRows(self: *const DetailedGridInfo, gpa: Allocator, zoom: f32) Error![]u8 {
        return self.rows.trackListString(gpa, zoom);
    }
    pub fn gridTemplateColumns(self: *const DetailedGridInfo, gpa: Allocator, zoom: f32) Error![]u8 {
        return self.columns.trackListString(gpa, zoom);
    }
};

pub const DetailedGridItemsInfo = struct { row_start: u16, row_end: u16, column_start: u16, column_end: u16 };

pub const CollapsedRange = struct { start: usize, end: usize };

pub const DetailedGridTracksInfo = struct {
    negative_implicit_tracks: u16,
    explicit_tracks: u16,
    positive_implicit_tracks: u16,
    positions: std.ArrayList(Line(f32)) = .empty,
    collapsed_tracks: std.ArrayList(CollapsedRange) = .empty,
    empty_axis_line: ?f32 = null,
    line_names: GridLineNames = .{},

    pub fn deinit(self: *DetailedGridTracksInfo, gpa: Allocator) void {
        self.positions.deinit(gpa);
        self.collapsed_tracks.deinit(gpa);
        self.line_names.deinit(gpa);
    }

    fn fromTracks(gpa: Allocator, counts: TrackCounts, tracks: []const GridTrack, line_names: GridLineNames) Error!DetailedGridTracksInfo {
        var info: DetailedGridTracksInfo = .{
            .negative_implicit_tracks = counts.negative_implicit,
            .explicit_tracks = counts.explicit,
            .positive_implicit_tracks = counts.positive_implicit,
            .line_names = line_names,
        };
        errdefer {
            info.positions.deinit(gpa);
            info.collapsed_tracks.deinit(gpa);
        }
        for (tracks) |t| {
            if (t.kind != .track) continue;
            if (t.is_collapsed) {
                const index = info.positions.items.len;
                if (info.collapsed_tracks.items.len > 0 and info.collapsed_tracks.items[info.collapsed_tracks.items.len - 1].end == index) {
                    info.collapsed_tracks.items[info.collapsed_tracks.items.len - 1].end += 1;
                } else try info.collapsed_tracks.append(gpa, .{ .start = index, .end = index + 1 });
            }
            try info.positions.append(gpa, .{ .start = t.offset, .end = t.offset + t.base_size });
        }
        if (info.positions.items.len == 0 and tracks.len > 0) info.empty_axis_line = tracks[0].offset;
        return info;
    }

    pub fn namesForLine(self: *const DetailedGridTracksInfo, line_index: usize) []const []const u8 {
        if (line_index < self.negative_implicit_tracks) return &.{};
        return self.line_names.line(line_index - self.negative_implicit_tracks);
    }

    pub fn trackListString(self: *const DetailedGridTracksInfo, gpa: Allocator, zoom: f32) Error![]u8 {
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        self.writeTrackList(&out.writer, zoom) catch return error.OutOfMemory;
        return out.toOwnedSlice();
    }

    pub fn writeTrackList(self: *const DetailedGridTracksInfo, w: *std.Io.Writer, zoom: f32) std.Io.Writer.Error!void {
        if (self.positions.items.len == 0) return w.writeAll("none");
        var needs_space = false;
        for (self.positions.items, 0..) |p, i| {
            const names = self.namesForLine(i);
            if (names.len > 0) {
                if (needs_space) try w.writeByte(' ');
                try writeLineNames(w, names);
                needs_space = true;
            }
            if (needs_space) try w.writeByte(' ');
            try w.print("{d}px", .{(p.end - p.start) / zoom});
            needs_space = true;
        }
        const trailing = self.namesForLine(self.positions.items.len);
        if (trailing.len > 0) {
            try w.writeByte(' ');
            try writeLineNames(w, trailing);
        }
    }

    fn writeLineNames(w: *std.Io.Writer, names: []const []const u8) std.Io.Writer.Error!void {
        try w.writeByte('[');
        for (names, 0..) |n, i| {
            if (i != 0) try w.writeByte(' ');
            try w.writeAll(n);
        }
        try w.writeByte(']');
    }

    fn resolveAbsoluteGridAxis(self: *const DetailedGridTracksInfo, p: Line(GridPlacement), areas: *const GridAreasMap, axis: named.GridAreaAxis, padding_start: f32, padding_end: f32, is_reversed: bool) Line(f32) {
        const counts: TrackCounts = .{ .negative_implicit = self.negative_implicit_tracks, .explicit = self.explicit_tracks, .positive_implicit = self.positive_implicit_tracks };
        const min_line: i32 = -@as(i32, counts.negative_implicit);
        const max_line: i32 = @as(i32, counts.explicit) + counts.positive_implicit;
        const resolved = types.resolveAbsolutelyPositionedGridTracks(types.intoOriginZero(self.line_names.resolveLineNames(p, areas, axis, self.explicit_tracks), self.explicit_tracks));
        const toIndex = struct {
            fn f(l: ?types.Oz, c: TrackCounts, mn: i32, mx: i32) ?usize {
                const v = l orelse return null;
                if (v < mn or v > mx) return null;
                const idx = c.tryTrackVecIndex(v) orelse return null;
                return idx / 2;
            }
        }.f;
        const start_idx = toIndex(resolved.start, counts, min_line, max_line);
        const end_idx = toIndex(resolved.end, counts, min_line, max_line);
        const positions = self.positions.items;
        const start_position: f32 = if (start_idx) |line| blk: {
            if (line < positions.len) break :blk self.absoluteTrackEdge(line, true, is_reversed);
            if (positions.len > 0) {
                const last = positions[positions.len - 1];
                break :blk if (is_reversed) last.start else last.end;
            }
            break :blk self.empty_axis_line orelse (if (is_reversed) padding_end else padding_start);
        } else if (is_reversed) padding_end else padding_start;
        const end_position: f32 = if (end_idx) |line| blk: {
            if (line >= 1 and line - 1 < positions.len) break :blk self.absoluteTrackEdge(line - 1, false, is_reversed);
            if (positions.len > 0) {
                const first = positions[0];
                break :blk if (is_reversed) first.end else first.start;
            }
            break :blk self.empty_axis_line orelse (if (is_reversed) padding_start else padding_end);
        } else if (is_reversed) padding_start else padding_end;
        if (is_reversed) return .{ .start = fmin(start_position, end_position), .end = start_position };
        return .{ .start = start_position, .end = fmax(start_position, end_position) };
    }

    fn absoluteTrackEdge(self: *const DetailedGridTracksInfo, index: usize, is_start: bool, is_reversed: bool) f32 {
        const ranges = self.collapsed_tracks.items;
        var ri: usize = 0;
        while (ri < ranges.len and ranges[ri].end <= index) ri += 1;
        var track = self.positions.items[index];
        if (ri < ranges.len and ranges[ri].start <= index and index < ranges[ri].end) {
            const range = ranges[ri];
            const adjacent: ?usize = if (is_start) range.end else if (range.start > 0) range.start - 1 else null;
            if (adjacent) |a| {
                if (a < self.positions.items.len) track = self.positions.items[a];
            }
        }
        return if (is_start != is_reversed) track.start else track.end;
    }
};

const Constants = struct {
    direction: Direction,
    contain: style_mod.Contain,
    claims: style_mod.ContainingBlockClaims,
    padding: Rect(f32),
    border: Rect(f32),
    padding_border_size: Size(f32),
    min_size: Size(?f32),
    max_size: Size(?f32),
    preferred_size: Size(?f32),
    scrollbar_gutter: Point(f32),
    is_scroll_container: bool,
    content_box_inset: Rect(f32),
    align_content: AlignContent,
    justify_content: AlignContent,
    align_items: AlignItems,
    justify_items: AlignItems,
    available_grid_space: Size(AvailableSpace),
    outer_node_size: Size(?f32),
    inner_min_size: Size(?f32),
    inner_max_size: Size(?f32),
    inner_node_size: Size(?f32),
};

fn computeConstants(tree: anytype, st: *const Style, inputs: LayoutInput) Constants {
    const c = common.calcOf(tree);
    const parent_size = inputs.parent_size;
    const direction = st.direction;
    const ar = st.aspect_ratio;
    const padding = style_mod.resolveRectOrZero(st.padding, parent_size.width, c);
    const border = style_mod.resolveRectOrZero(st.border, parent_size.width, c);
    const pb = padding.add(border);
    const pb_size = pb.sumAxes();
    const bsa = if (st.box_sizing == .content_box) pb_size else geo.size_zero;
    const min_size = mm.maybeAdd(style_mod.resolveSize(st.min_size, parent_size, c).maybeApplyAspectRatio(ar), bsa);
    const max_size = mm.maybeAdd(style_mod.resolveSize(st.max_size, parent_size, c).maybeApplyAspectRatio(ar), bsa);
    const preferred_size = if (inputs.sizing_mode == .inherent_size)
        mm.maybeAdd(style_mod.resolveSize(st.size, parent_size, c).maybeApplyAspectRatio(ar), bsa)
    else
        geo.size_none;
    const scrollbar_gutter: Point(f32) = .{
        .x = if (st.overflow.y == .scroll) st.scrollbar_width else 0,
        .y = if (st.overflow.x == .scroll) st.scrollbar_width else 0,
    };
    const is_scroll_container = st.overflow.x.isScrollContainer() or st.overflow.y.isScrollContainer();
    var content_box_inset = pb;
    content_box_inset.bottom += scrollbar_gutter.y;
    switch (direction) {
        .ltr => content_box_inset.right += scrollbar_gutter.x,
        .rtl => content_box_inset.left += scrollbar_gutter.x,
    }
    const align_content = if (st.align_content.keyword == .normal) AlignContent.stretch else st.align_content;
    const justify_content = if (st.justify_content.keyword == .normal) AlignContent.stretch else st.justify_content;
    const known_or_pref = inputs.known_dimensions.orElse(preferred_size);
    const constrained: Size(AvailableSpace) = mm.maybeMax(mm.maybeClamp(Size(AvailableSpace){
        .width = if (known_or_pref.width) |w| .{ .definite = w } else inputs.available_space.width,
        .height = if (known_or_pref.height) |h| .{ .definite = h } else inputs.available_space.height,
    }, min_size, max_size), pb_size);
    const available_grid_space: Size(AvailableSpace) = .{
        .width = switch (constrained.width) {
            .definite => |v| .{ .definite = v - content_box_inset.horizontalAxisSum() },
            else => constrained.width,
        },
        .height = switch (constrained.height) {
            .definite => |v| .{ .definite = v - content_box_inset.verticalAxisSum() },
            else => constrained.height,
        },
    };
    const outer = mm.maybeMax(mm.maybeClamp(known_or_pref, min_size, max_size), pb_size);
    return .{
        .direction = direction,
        .contain = st.contain,
        .claims = st.isContainingBlock(),
        .padding = padding,
        .border = border,
        .padding_border_size = pb_size,
        .min_size = min_size,
        .max_size = max_size,
        .preferred_size = preferred_size,
        .scrollbar_gutter = scrollbar_gutter,
        .is_scroll_container = is_scroll_container,
        .content_box_inset = content_box_inset,
        .align_content = align_content,
        .justify_content = justify_content,
        .align_items = st.align_items,
        .justify_items = st.justify_items,
        .available_grid_space = available_grid_space,
        .outer_node_size = outer,
        .inner_min_size = mm.maybeSub(min_size, content_box_inset.sumAxes()),
        .inner_max_size = mm.maybeSub(max_size, content_box_inset.sumAxes()),
        .inner_node_size = .{
            .width = if (outer.width) |w| w - content_box_inset.horizontalAxisSum() else null,
            .height = if (outer.height) |h| h - content_box_inset.verticalAxisSum() else null,
        },
    };
}

fn sumBase(tracks: []const GridTrack) f32 {
    var s: f32 = 0;
    for (tracks) |t| s += t.base_size;
    return s;
}

/// Check whether items' min-content contributions in `axis` changed after the other axis was
/// re-sized (updating the caches as Taffy does).
fn intrinsicContributionChanged(tree: anytype, items: []GridItem, axis: geo.AbstractAxis, axis_tracks: []const GridTrack, other_tracks: []const GridTrack, inner_node_size: Size(?f32)) Error!bool {
    const c = common.calcOf(tree);
    var any = false;
    for (items) |*item| {
        const crosses = if (axis == .inline_axis) item.crosses_intrinsic_column else item.crosses_intrinsic_row;
        if (!crosses) continue;
        const gas = item.gridAreaSize(axis, axis_tracks, other_tracks, inner_node_size, track_sizing.Estimator{ .kind = .base_size, .c = c }, c);
        const avail = gas.with(axis, null);
        const v = try item.minContentContribution(axis, tree, gas, avail);
        const old = item.min_content_contribution_cache.get(axis);
        if (old == null or old.? != v) any = true;
        item.grid_area_size_cache = gas;
        item.min_content_contribution_cache.set(axis, v);
        item.max_content_contribution_cache.set(axis, null);
        item.minimum_contribution_cache.set(axis, null);
    }
    return any;
}

fn clearAxisCaches(items: []GridItem, axis: geo.AbstractAxis) void {
    for (items) |*item| {
        item.grid_area_size_cache = null;
        item.min_content_contribution_cache.set(axis, null);
        item.max_content_contribution_cache.set(axis, null);
        item.minimum_contribution_cache.set(axis, null);
    }
}

pub fn computeGridLayout(tree: anytype, node: NodeId, inputs: LayoutInput) Error!LayoutOutput {
    const gpa = tree.allocator();
    const c = common.calcOf(tree);
    const st: *const Style = tree.getStyle(node);
    const k = computeConstants(tree, st, inputs);
    const run_mode = inputs.run_mode;
    var inner_node_size = k.inner_node_size;

    if (run_mode == .compute_size) {
        if (k.outer_node_size.width) |w| if (k.outer_node_size.height) |h| return LayoutOutput.fromOuterSize(.{ .width = w, .height = h });
        if (inputs.axis == .horizontal) {
            if (k.outer_node_size.width) |w| return LayoutOutput.fromOuterSize(.{ .width = w, .height = 0 });
        }
    }

    // 2. Explicit grid
    const auto_fit_container_size = mm.maybeSub(mm.maybeMax(mm.maybeClamp(k.outer_node_size.orElse(k.max_size).orElse(k.min_size), k.min_size, k.max_size), k.padding_border_size), k.content_box_inset.sumAxes());
    const strat_w: placement.AutoRepeatStrategy = if (k.outer_node_size.width orelse k.max_size.width) |_| .max_repetitions_that_do_not_overflow else .min_repetitions_that_do_overflow;
    const strat_h: placement.AutoRepeatStrategy = if (k.outer_node_size.height orelse k.max_size.height) |_| .max_repetitions_that_do_not_overflow else .min_repetitions_that_do_overflow;
    const col_explicit = placement.computeExplicitGridSizeInAxis(st, auto_fit_container_size.width, strat_w, c, .horizontal);
    const row_explicit = placement.computeExplicitGridSizeInAxis(st, auto_fit_container_size.height, strat_h, c, .vertical);

    var resolver = try named.NamedLineResolver.init(gpa, st, col_explicit.auto_repetitions, row_explicit.auto_repetitions);
    defer resolver.deinit();
    const explicit_col_count = @min(@max(col_explicit.track_count, resolver.area_column_count), types.max_grid_tracks);
    const explicit_row_count = @min(@max(row_explicit.track_count, resolver.area_row_count), types.max_grid_tracks);
    resolver.explicit_column_count = explicit_col_count;
    resolver.explicit_row_count = explicit_row_count;
    var col_line_names = try resolver.detailedLineNames(.horizontal);
    var col_names_owned = true;
    defer if (col_names_owned) col_line_names.deinit(gpa);
    var row_line_names = try resolver.detailedLineNames(.vertical);
    var row_names_owned = true;
    defer if (row_names_owned) row_line_names.deinit(gpa);

    // 3. Grid items
    const child_count = tree.childCount(node);
    var items: std.ArrayList(GridItem) = .empty;
    defer {
        for (items.items) |*it| it.oof_candidates.deinit(gpa);
        items.deinit(gpa);
    }
    var placements: std.ArrayList(placement.ItemPlacement) = .empty;
    defer placements.deinit(gpa);
    try items.ensureTotalCapacity(gpa, child_count);
    try placements.ensureTotalCapacity(gpa, child_count);
    for (0..child_count) |index| {
        const child = tree.childId(node, index);
        const cs: *const Style = tree.getStyle(child);
        if (cs.boxGenerationMode() == .none or cs.position.isOutOfFlow()) continue;
        placements.appendAssumeCapacity(.{
            .horizontal = types.intoOriginZero(resolver.resolveColumnNames(cs.grid_column), explicit_col_count),
            .vertical = types.intoOriginZero(resolver.resolveRowNames(cs.grid_row), explicit_row_count),
        });
        items.appendAssumeCapacity(.init(child, cs, k.align_items, k.justify_items, @intCast(index)));
    }

    // 4-5. Placement
    const est = placement.computeGridSizeEstimate(explicit_col_count, explicit_row_count, placements.items);
    var matrix = try types.CellOccupancyMatrix.init(gpa, est.columns, est.rows);
    defer matrix.deinit();
    {
        const areas = try gpa.alloc(placement.PlacedArea, items.items.len);
        defer gpa.free(areas);
        for (areas) |*a| a.* = .{ .column = .{ .start = 0, .end = 0 }, .row = .{ .start = 0, .end = 0 } };
        try placement.placeGridItems(&matrix, areas, placements.items, st.grid_auto_flow);
        for (items.items, areas) |*it, a| {
            it.column = a.column;
            it.row = a.row;
        }
    }
    const final_col_counts = matrix.trackCounts(.horizontal);
    const final_row_counts = matrix.trackCounts(.vertical);

    var columns: std.ArrayList(GridTrack) = .empty;
    defer columns.deinit(gpa);
    var rows: std.ArrayList(GridTrack) = .empty;
    defer rows.deinit(gpa);
    try placement.initializeGridTracks(gpa, &columns, final_col_counts, st, .horizontal, col_explicit.auto_repetitions, &matrix);
    try placement.initializeGridTracks(gpa, &rows, final_row_counts, st, .vertical, row_explicit.auto_repetitions, &matrix);

    // 6. Track sizing
    track_sizing.resolveItemTrackIndexes(items.items, final_col_counts, final_row_counts);
    track_sizing.determineIfItemCrossesFlexibleOrIntrinsicTracks(items.items, columns.items, rows.items);
    var has_baseline_aligned_item = false;
    for (items.items) |*it| {
        if (it.participatesInBaselineAlignment()) has_baseline_aligned_item = true;
    }
    const base_est: track_sizing.Estimator = .{ .kind = .base_size, .c = c };

    try track_sizing.trackSizingAlgorithm(tree, .inline_axis, k.inner_min_size.width, k.inner_max_size.width, k.justify_content, k.align_content, k.available_grid_space, inner_node_size, columns.items, rows.items, items.items, .{ .kind = .definite_max, .c = c }, has_baseline_aligned_item);
    const initial_column_sum = sumBase(columns.items);
    if (inner_node_size.width == null) inner_node_size.width = initial_column_sum;

    if (run_mode == .compute_size and inputs.axis == .horizontal) {
        const width = fmax(mm.maybeClamp(initial_column_sum + k.content_box_inset.horizontalAxisSum(), k.min_size.width, k.max_size.width), k.padding_border_size.width);
        return LayoutOutput.fromOuterSize(.{ .width = width, .height = 0 });
    }
    for (items.items) |*it| it.grid_area_size_cache = null;

    try track_sizing.trackSizingAlgorithm(tree, .block_axis, k.inner_min_size.height, k.inner_max_size.height, k.align_content, k.justify_content, k.available_grid_space, inner_node_size, rows.items, columns.items, items.items, base_est, false);
    const initial_row_sum = sumBase(rows.items);

    // Container size
    const resolved_style_size = inputs.known_dimensions.orElse(k.preferred_size);
    var border_box: Size(f32) = .{
        .width = fmax(mm.maybeClamp(resolved_style_size.width orelse initial_column_sum + k.content_box_inset.horizontalAxisSum(), k.min_size.width, k.max_size.width), k.padding_border_size.width),
        .height = fmax(mm.maybeClamp(resolved_style_size.height orelse initial_row_sum + k.content_box_inset.verticalAxisSum(), k.min_size.height, k.max_size.height), k.padding_border_size.height),
    };
    var content_box: Size(f32) = .{
        .width = fmax(0, border_box.width - k.content_box_inset.horizontalAxisSum()),
        .height = fmax(0, border_box.height - k.content_box_inset.verticalAxisSum()),
    };
    if (run_mode == .compute_size) return LayoutOutput.fromOuterSize(border_box);

    inner_node_size = content_box.toOptional();

    var has_percentage_column = false;
    for (columns.items) |*t| {
        if (t.usesPercentage()) has_percentage_column = true;
    }
    var has_percentage_row = false;
    for (rows.items) |*t| {
        if (t.usesPercentage()) has_percentage_row = true;
    }
    var rerun_column_sizing = k.outer_node_size.width == null and has_percentage_column;
    var column_changed = false;
    if (!rerun_column_sizing) {
        column_changed = try intrinsicContributionChanged(tree, items.items, .inline_axis, columns.items, rows.items, inner_node_size);
        rerun_column_sizing = column_changed;
    } else {
        clearAxisCaches(items.items, .inline_axis);
    }
    var rerun_row_sizing = k.outer_node_size.height == null and has_percentage_row;
    var row_changed = false;
    if (rerun_row_sizing) clearAxisCaches(items.items, .block_axis);

    if (rerun_column_sizing) {
        try track_sizing.trackSizingAlgorithm(tree, .inline_axis, k.inner_min_size.width, k.inner_max_size.width, k.justify_content, k.align_content, k.available_grid_space, inner_node_size, columns.items, rows.items, items.items, base_est, has_baseline_aligned_item);
        if (!rerun_row_sizing) {
            row_changed = try intrinsicContributionChanged(tree, items.items, .block_axis, rows.items, columns.items, inner_node_size);
            rerun_row_sizing = row_changed;
        }
    }
    if (rerun_row_sizing) {
        try track_sizing.trackSizingAlgorithm(tree, .block_axis, k.inner_min_size.height, k.inner_max_size.height, k.align_content, k.justify_content, k.available_grid_space, inner_node_size, rows.items, columns.items, items.items, base_est, false);
    }
    if ((column_changed and !has_percentage_column) or (row_changed and !has_percentage_row)) {
        const final_column_sum = sumBase(columns.items);
        const final_row_sum = sumBase(rows.items);
        if (column_changed and !has_percentage_column) {
            border_box.width = fmax(mm.maybeClamp(resolved_style_size.width orelse final_column_sum + k.content_box_inset.horizontalAxisSum(), k.min_size.width, k.max_size.width), k.padding_border_size.width);
            content_box.width = fmax(0, border_box.width - k.content_box_inset.horizontalAxisSum());
        }
        if (row_changed and !has_percentage_row) {
            border_box.height = fmax(mm.maybeClamp(resolved_style_size.height orelse final_row_sum + k.content_box_inset.verticalAxisSum(), k.min_size.height, k.max_size.height), k.padding_border_size.height);
            content_box.height = fmax(0, border_box.height - k.content_box_inset.verticalAxisSum());
        }
    }

    // 8. Track alignment
    const direction = k.direction;
    const padding = k.padding;
    const border = k.border;
    const scrollbar_gutter = k.scrollbar_gutter;
    const inline_without_scrollbar = fmax(border_box.width - k.padding_border_size.width, 0);
    const inline_gutter = fmin(scrollbar_gutter.x, inline_without_scrollbar);
    alignment.alignTracks(content_box.width, .{
        .start = padding.left + (if (direction.isRtl()) inline_gutter else 0),
        .end = padding.right + (if (direction.isRtl()) 0 else inline_gutter),
    }, .{ .start = border.left, .end = border.right }, columns.items, k.justify_content, direction.isRtl());
    alignment.alignTracks(content_box.height, .{ .start = padding.top, .end = padding.bottom }, .{ .start = border.top, .end = border.bottom }, rows.items, k.align_content, false);

    // 9. Items
    var item_overflow_rect = geo.rect_zero;
    var oof_candidates: OofCandidates = .{};
    errdefer oof_candidates.deinit(gpa);
    const padding_box_inset = border.add(.{
        .left = if (direction.isRtl()) scrollbar_gutter.x else 0,
        .right = if (direction.isRtl()) 0 else scrollbar_gutter.x,
        .top = 0,
        .bottom = scrollbar_gutter.y,
    });
    const overflow_container: common.ScrollableOverflowContainer = .{
        .parent_is_scroll_container = k.is_scroll_container,
        .parent_size = .{ .width = border_box.width - padding_box_inset.horizontalAxisSum(), .height = 0 },
        .reversed = .{ .x = direction.isRtl(), .y = false },
        .padding = padding,
    };
    const cols = columns.items;
    for (items.items, 0..) |*item, index| {
        const area: Rect(f32) = .{
            .top = rows.items[@as(usize, item.row_indexes.start) + 1].offset,
            .bottom = rows.items[item.row_indexes.end].offset,
            .left = if (direction.isRtl()) cols[@as(usize, item.column_indexes.end) - 1].offset else cols[@as(usize, item.column_indexes.start) + 1].offset,
            .right = if (direction.isRtl()) cols[item.column_indexes.start].offset else cols[item.column_indexes.end].offset,
        };
        const r = try alignment.alignAndPositionItem(tree, item.node, @intCast(index), area, .{ .width = area.right - area.left, .height = area.bottom - area.top }, k.justify_items, k.align_items, item.baseline_shim, direction, padding_box_inset, &overflow_container, &item.oof_candidates);
        item.y_position = r.y_position;
        item.height = r.height;
        item.baseline = r.baseline;
        item_overflow_rect = item_overflow_rect.unionWith(r.overflow_contribution);
    }

    // Hidden and out-of-flow children, merging bubbled candidates in document order
    var order: u32 = @intCast(items.items.len);
    var next_item: usize = 0;
    for (0..child_count) |index| {
        if (next_item < items.items.len and items.items[next_item].source_order == index) {
            try oof_candidates.append(gpa, &items.items[next_item].oof_candidates);
            next_item += 1;
            continue;
        }
        const child = tree.childId(node, index);
        const cs: *const Style = tree.getStyle(child);
        if (cs.boxGenerationMode() == .none) {
            tree.setUnroundedLayout(child, &Layout.withOrder(order));
            var o = try common.performChildLayout(tree, child, geo.size_none, geo.size_none, style_mod.available_max_content, .inherent_size, geo.line_false);
            o.deinit(gpa);
            order += 1;
            continue;
        }
        if (cs.position.isOutOfFlow()) {
            const position = cs.position;
            const justify_self = (cs.justify_self orelse k.justify_items).resolveSelfRelative(cs.direction, direction, true);
            const align_self = (cs.align_self orelse k.align_items).resolveSelfRelative(cs.direction, direction, false);
            const area: Rect(f32) = if (k.claims.forPosition(position))
                resolveStaticPositionGridArea(cs, &resolver, final_row_counts, final_col_counts, rows.items, columns.items, direction, border, scrollbar_gutter, border_box)
            else
                .{
                    .left = border.left + padding.left + (if (direction.isRtl()) scrollbar_gutter.x else 0),
                    .right = border_box.width - border.right - padding.right - (if (direction.isRtl()) 0 else scrollbar_gutter.x),
                    .top = border.top + padding.top,
                    .bottom = border_box.height - border.bottom - padding.bottom - scrollbar_gutter.y,
                };
            try oof_candidates.push(gpa, .{
                .node = child,
                .order = order,
                .position = position,
                .static_position = .{
                    .x = .fromAlignment(justify_self, .{ .start = area.left, .end = area.right }, direction.isRtl()),
                    .y = .fromAlignment(align_self, .{ .start = area.top, .end = area.bottom }, false),
                },
            });
            order += 1;
        }
    }
    const absolute_position_area = border_box.sub(padding_box_inset.sumAxes());
    const absolute_position_offset: Point(f32) = .{ .x = padding_box_inset.left, .y = padding_box_inset.top };

    // Detailed grid info (needed by the out-of-flow pass)
    {
        const areas = resolver.populateDetailedLineResolvers(&row_line_names, &col_line_names);
        var info: DetailedGridInfo = .{
            .rows = undefined,
            .columns = undefined,
            .areas = areas,
        };
        row_names_owned = false;
        info.rows = DetailedGridTracksInfo.fromTracks(gpa, final_row_counts, rows.items, row_line_names) catch |e| {
            info.areas.deinit(gpa);
            row_line_names.deinit(gpa);
            return e;
        };
        col_names_owned = false;
        info.columns = DetailedGridTracksInfo.fromTracks(gpa, final_col_counts, columns.items, col_line_names) catch |e| {
            info.areas.deinit(gpa);
            info.rows.deinit(gpa);
            col_line_names.deinit(gpa);
            return e;
        };
        errdefer info.deinit(gpa);
        try info.items.ensureTotalCapacity(gpa, items.items.len);
        for (items.items) |*it| info.items.appendAssumeCapacity(.{
            .row_start = it.row_indexes.start / 2 + 1,
            .row_end = it.row_indexes.end / 2 + 1,
            .column_start = it.column_indexes.start / 2 + 1,
            .column_end = it.column_indexes.end / 2 + 1,
        });
        setDetailed(tree, node, info);
    }
    const oof_area: tree_mod.OofPositioningArea = .{ .size = absolute_position_area, .offset = absolute_position_offset };

    const client_width = fmax(border_box.width - border.horizontalAxisSum() - scrollbar_gutter.x, 0);
    const overflow_rect = if (k.is_scroll_container)
        item_overflow_rect.unionWith(.{
            .left = if (direction.isRtl()) fmin(client_width - padding.left, 0) else 0,
            .right = if (direction.isRtl()) client_width else padding.right,
            .top = 0,
            .bottom = padding.bottom,
        })
    else
        item_overflow_rect.unionWith(.{ .left = 0, .right = if (direction.isRtl()) client_width else 0, .top = 0, .bottom = 0 });
    const scrollable = common.finalizeScrollableOverflow(
        overflow_rect,
        border_box.sub(border.sumAxes()).sub(.{ .width = scrollbar_gutter.x, .height = scrollbar_gutter.y }),
        .{ .x = direction.isRtl(), .y = false },
        k.is_scroll_container,
    );

    if (items.items.len == 0) {
        var output = LayoutOutput.fromSizes(border_box, scrollable);
        output.oof_candidates = oof_candidates;
        output.oof_positioning_area = oof_area;
        return output;
    }

    const baseline: ?f32 = if (k.contain.suppressesBaseline()) null else blk: {
        var first_row: u16 = std.math.maxInt(u16);
        for (items.items) |*it| first_row = @min(first_row, it.row_indexes.start);
        var first: ?*const GridItem = null;
        var chosen: ?*const GridItem = null;
        for (items.items) |*it| {
            if (it.row_indexes.start != first_row) continue;
            if (first == null) {
                first = it;
                if (it.participatesInBaselineAlignment()) {
                    chosen = it;
                    break;
                }
                continue;
            }
            if (it.participatesInBaselineAlignment()) {
                chosen = it;
                break;
            }
        }
        const item = chosen orelse first.?;
        break :blk item.y_position + (item.baseline orelse item.height);
    };
    var output = LayoutOutput.fromSizesAndBaselines(border_box, scrollable, .fromFirst(baseline));
    output.oof_candidates = oof_candidates;
    output.oof_positioning_area = oof_area;
    return output;
}

fn resolveStaticPositionGridArea(
    cs: *const Style,
    resolver: *const named.NamedLineResolver,
    final_row_counts: TrackCounts,
    final_col_counts: TrackCounts,
    rows: []const GridTrack,
    columns: []const GridTrack,
    direction: Direction,
    border: Rect(f32),
    scrollbar_gutter: Point(f32),
    container_border_box: Size(f32),
) Rect(f32) {
    const col_lines = types.resolveAbsolutelyPositionedGridTracks(types.intoOriginZero(resolver.resolveColumnNames(cs.grid_column), final_col_counts.explicit));
    const row_lines = types.resolveAbsolutelyPositionedGridTracks(types.intoOriginZero(resolver.resolveRowNames(cs.grid_row), final_row_counts.explicit));
    const ci: Line(?usize) = .{
        .start = if (col_lines.start) |l| final_col_counts.tryTrackVecIndex(l) else null,
        .end = if (col_lines.end) |l| final_col_counts.tryTrackVecIndex(l) else null,
    };
    const ri: Line(?usize) = .{
        .start = if (row_lines.start) |l| final_row_counts.tryTrackVecIndex(l) else null,
        .end = if (row_lines.end) |l| final_row_counts.tryTrackVecIndex(l) else null,
    };
    const S = struct {
        fn asStart(t: []const GridTrack, i: usize) f32 {
            return if (i + 1 < t.len) t[i + 1].offset else t[i].offset;
        }
        fn asEnd(t: []const GridTrack, i: usize) f32 {
            if (i == 0) return if (t.len > 1) t[1].offset else t[0].offset;
            return t[i].offset;
        }
        fn rtlAsStart(t: []const GridTrack, i: usize) f32 {
            if (t.len > i + 1) return t[i].offset;
            if (i == 0) return t[0].offset;
            return t[i - 1].offset;
        }
        fn rtlAsEnd(t: []const GridTrack, i: usize) f32 {
            return if (i == 0) t[0].offset else t[i - 1].offset;
        }
    };
    var left: f32 = undefined;
    var right: f32 = undefined;
    if (direction.isRtl()) {
        left = if (ci.end) |i| S.rtlAsEnd(columns, i) else border.left + scrollbar_gutter.x;
        right = if (ci.start) |i| S.rtlAsStart(columns, i) else container_border_box.width - border.right;
    } else {
        left = if (ci.start) |i| S.asStart(columns, i) else border.left;
        right = if (ci.end) |i| S.asEnd(columns, i) else container_border_box.width - border.right - scrollbar_gutter.x;
    }
    return .{
        .top = if (ri.start) |i| S.asStart(rows, i) else border.top,
        .bottom = if (ri.end) |i| S.asEnd(rows, i) else container_border_box.height - border.bottom - scrollbar_gutter.y,
        .left = left,
        .right = right,
    };
}

test "grid: template areas, named lines, dense auto-placement, absolute grid areas" {
    const TaffyTree = @import("../taffy_tree.zig").TaffyTree;
    const gpa = std.testing.allocator;
    var tree = TaffyTree(void).init(gpa);
    defer tree.deinit();
    const S = style_mod.TrackSizingFunction;
    const T = style_mod.GridTemplateComponent;
    // "head head" / "side main", columns 50px 100px, rows 20px 30px
    const areas = [_]style_mod.GridTemplateArea{
        .{ .name = "head", .row_start = 1, .row_end = 2, .column_start = 1, .column_end = 3 },
        .{ .name = "side", .row_start = 2, .row_end = 3, .column_start = 1, .column_end = 2 },
        .{ .name = "main", .row_start = 2, .row_end = 3, .column_start = 2, .column_end = 3 },
    };
    const main = try tree.newLeaf(.{ .grid_row = .{ .start = .{ .named_line = .{ .name = "main" } }, .end = .auto }, .grid_column = .{ .start = .{ .named_line = .{ .name = "main" } }, .end = .auto } });
    const head = try tree.newLeaf(.{ .grid_row = .{ .start = .{ .named_line = .{ .name = "head" } }, .end = .auto }, .grid_column = .{ .start = .{ .named_line = .{ .name = "head-start" } }, .end = .{ .named_line = .{ .name = "head-end" } } } });
    const side = try tree.newLeaf(.{ .grid_column = .{ .start = .{ .named_line = .{ .name = "side" } }, .end = .auto } });
    const abs = try tree.newLeaf(.{ .position = .absolute, .inset = .{ .left = .zero, .right = .zero, .top = .zero, .bottom = .zero }, .grid_row = .{ .start = .{ .named_line = .{ .name = "main" } }, .end = .auto }, .grid_column = .{ .start = .{ .named_line = .{ .name = "main" } }, .end = .auto } });
    const grid = try tree.newWithChildren(.{
        .display = .grid,
        .position = .relative,
        .grid_template_columns = &.{ T{ .single = S.px(50) }, T{ .single = S.px(100) } },
        .grid_template_rows = &.{ T{ .single = S.px(20) }, T{ .single = S.px(30) } },
        .grid_template_areas = .{ .areas = &areas, .row_count = 2, .column_count = 2 },
        .grid_auto_flow = .row_dense,
    }, &.{ main, head, side, abs });
    const root = try tree.newWithChildren(.{ .display = .block }, &.{grid});
    try tree.computeLayout(root, style_mod.available_max_content);
    const expectRect = struct {
        fn f(l: *const Layout, x: f32, y: f32, w: f32, h: f32) !void {
            try std.testing.expectEqual(x, l.location.x);
            try std.testing.expectEqual(y, l.location.y);
            try std.testing.expectEqual(w, l.size.width);
            try std.testing.expectEqual(h, l.size.height);
        }
    }.f;
    try expectRect(tree.layout(main), 50, 20, 100, 30);
    try expectRect(tree.layout(head), 0, 0, 150, 20);
    try expectRect(tree.layout(side), 0, 20, 50, 30);
    try expectRect(tree.layout(abs), 50, 20, 100, 30);
    const info = tree.detailedGridInfo(grid).?;
    const cols = try info.gridTemplateColumns(gpa, 1);
    defer gpa.free(cols);
    try std.testing.expectEqualStrings("50px 100px", cols);
    try std.testing.expectEqual(@as(usize, 3), info.items.items.len);
}
