//! The explicit grid, the implicit grid size estimate and grid item placement (port of
//! taffy/src/compute/grid/{explicit_grid,implicit_grid,placement}.rs).

const std = @import("std");
const Allocator = std.mem.Allocator;
const geo = @import("../../geometry.zig");
const style_mod = @import("../../style.zig");
const tree_mod = @import("../../tree.zig");
const types = @import("types.zig");
const Line = geo.Line;
const AbsoluteAxis = geo.AbsoluteAxis;
const Style = style_mod.Style;
const Length = style_mod.Length;
const TrackSizingFunction = style_mod.TrackSizingFunction;
const GridTemplateComponent = style_mod.GridTemplateComponent;
const GridAutoFlow = style_mod.GridAutoFlow;
const Error = tree_mod.Error;
const Oz = types.Oz;
const Placement = types.Placement;
const TrackCounts = types.TrackCounts;
const GridTrack = types.GridTrack;
const CellOccupancyMatrix = types.CellOccupancyMatrix;
const max_grid_tracks = types.max_grid_tracks;

// ---------------------------------------------------------------- explicit grid

pub const AutoRepeatStrategy = enum { max_repetitions_that_do_not_overflow, min_repetitions_that_do_overflow };

pub const ExplicitSize = struct { auto_repetitions: u16, track_count: u16 };

fn trackDefiniteValue(f: TrackSizingFunction, parent_size: ?f32, c: style_mod.Calc) f32 {
    const max_size = f.max.definiteValue(parent_size, c);
    const min_size = f.min.definiteValue(parent_size, c);
    if (max_size) |m| return if (min_size) |n| geo.fmax(m, n) else m;
    return min_size.?;
}

pub fn computeExplicitGridSizeInAxis(st: *const Style, auto_fit_container_size: ?f32, strategy: AutoRepeatStrategy, c: style_mod.Calc, axis: AbsoluteAxis) ExplicitSize {
    const template = if (axis == .horizontal) st.grid_template_columns else st.grid_template_rows;
    if (template.len == 0) return .{ .auto_repetitions = 0, .track_count = 0 };
    for (template) |def| switch (def) {
        .repeat => |r| if (r.trackCount() == 0) return .{ .auto_repetitions = 0, .track_count = 0 },
        .single => {},
    };
    var non_auto: u32 = 0;
    for (template) |def| {
        const add: u32 = switch (def) {
            .single => 1,
            .repeat => |r| switch (r.count) {
                .count => |n| @as(u32, n) * r.trackCount(),
                else => 0,
            },
        };
        non_auto +|= add;
    }
    const non_auto_repeating_track_count: u16 = @intCast(@min(non_auto, max_grid_tracks));
    var auto_repetition_count: u16 = 0;
    var all_fixed = true;
    for (template) |def| {
        if (def.isAutoRepetition()) auto_repetition_count += 1;
        switch (def) {
            .single => |f| if (!f.hasFixedComponent()) {
                all_fixed = false;
            },
            .repeat => |r| for (r.tracks) |f| if (!f.hasFixedComponent()) {
                all_fixed = false;
            },
        }
    }
    const template_is_valid = auto_repetition_count == 0 or (auto_repetition_count == 1 and all_fixed);
    if (!template_is_valid) return .{ .auto_repetitions = 0, .track_count = 0 };
    if (auto_repetition_count == 0) return .{ .auto_repetitions = 0, .track_count = non_auto_repeating_track_count };

    var insertion_point: u32 = 0;
    var repetition: style_mod.GridTemplateRepetition = undefined;
    for (template) |def| switch (def) {
        .single => insertion_point +|= 1,
        .repeat => |r| switch (r.count) {
            .count => |n| insertion_point +|= @as(u32, n) * r.trackCount(),
            else => {
                repetition = r;
                break;
            },
        },
    };
    const repetition_track_count: u16 = repetition.trackCount();

    const num_repetitions: u32 = if (auto_fit_container_size) |inner_container_size| blk: {
        const parent_size: ?f32 = inner_container_size;
        var non_repeating_used: f32 = 0;
        for (template) |def| non_repeating_used += switch (def) {
            .single => |f| trackDefiniteValue(f, parent_size, c),
            .repeat => |r| switch (r.count) {
                .count => |n| sum: {
                    var s: f32 = 0;
                    for (r.tracks) |f| s += trackDefiniteValue(f, parent_size, c);
                    break :sum s * @as(f32, @floatFromInt(n));
                },
                else => 0,
            },
        };
        const gap = (if (axis == .horizontal) st.gap.width else st.gap.height).resolveOrZero(inner_container_size, c);
        var per_rep_track: f32 = 0;
        for (repetition.tracks) |f| per_rep_track += trackDefiniteValue(f, parent_size, c);
        const first = non_repeating_used + per_rep_track +
            @as(f32, @floatFromInt((@as(u32, non_auto_repeating_track_count) + repetition_track_count) -| 1)) * gap;
        if (first > inner_container_size) break :blk 1;
        const per_rep_gap = @as(f32, @floatFromInt(repetition_track_count)) * gap;
        const per_rep = per_rep_track + per_rep_gap;
        const fit = (inner_container_size - first) / per_rep;
        const rounded = switch (strategy) {
            .max_repetitions_that_do_not_overflow => @floor(fit),
            .min_repetitions_that_do_overflow => @ceil(fit),
        };
        break :blk saturatingU32(rounded) +| 1;
    } else 1;

    const remaining_tracks = @as(u32, max_grid_tracks) -| insertion_point;
    const reps: u16 = if (remaining_tracks == 0) 0 else r: {
        const max_reps = std.math.divCeil(u32, remaining_tracks, repetition_track_count) catch unreachable;
        break :r @intCast(std.math.clamp(num_repetitions, 1, max_reps));
    };
    const count: u16 = @intCast(@min(@as(u32, non_auto_repeating_track_count) + @as(u32, repetition_track_count) * reps, max_grid_tracks));
    return .{ .auto_repetitions = reps, .track_count = count };
}

/// Rust's saturating `f32 as u32`.
fn saturatingU32(v: f32) u32 {
    if (std.math.isNan(v) or v <= 0) return 0;
    if (v >= 4294967295.0) return std.math.maxInt(u32);
    return @intFromFloat(v);
}

pub fn initializeGridTracks(
    gpa: Allocator,
    tracks: *std.ArrayList(GridTrack),
    counts: TrackCounts,
    st: *const Style,
    axis: AbsoluteAxis,
    auto_repetition_count: u16,
    occupancy: *const CellOccupancyMatrix,
) Error!void {
    const template = if (axis == .horizontal) st.grid_template_columns else st.grid_template_rows;
    const auto_tracks = if (axis == .horizontal) st.grid_auto_columns else st.grid_auto_rows;
    const gap: Length = if (axis == .horizontal) st.gap.width else st.gap.height;
    tracks.clearRetainingCapacity();
    try tracks.ensureTotalCapacity(gpa, counts.len() * 2 + 1);
    tracks.appendAssumeCapacity(.gutter(gap));
    const auto_track_count = auto_tracks.len;

    if (counts.negative_implicit > 0) {
        if (auto_track_count == 0) {
            try createImplicitTracks(gpa, tracks, counts.negative_implicit, &.{}, 0, gap);
        } else {
            const offset = auto_track_count - (@as(usize, counts.negative_implicit) % auto_track_count);
            try createImplicitTracks(gpa, tracks, counts.negative_implicit, auto_tracks, offset, gap);
        }
    }
    var current_track_index: usize = counts.negative_implicit;
    const explicit_track_limit: usize = @as(usize, counts.negative_implicit) + counts.explicit;

    if (counts.explicit > 0) {
        for (template) |def| switch (def) {
            .single => |f| if (current_track_index < explicit_track_limit) {
                try tracks.append(gpa, .new(f.min, f.max));
                try tracks.append(gpa, .gutter(gap));
                current_track_index += 1;
            },
            .repeat => |rep| switch (rep.count) {
                .count => |n| {
                    const repeated = @min(@as(usize, rep.trackCount()) * n, explicit_track_limit - current_track_index);
                    for (0..repeated) |i| {
                        const f = rep.tracks[i % rep.tracks.len];
                        try tracks.append(gpa, .new(f.min, f.max));
                        try tracks.append(gpa, .gutter(gap));
                        current_track_index += 1;
                    }
                },
                .auto_fill, .auto_fit => {
                    const repeated = @min(@as(usize, rep.trackCount()) * auto_repetition_count, explicit_track_limit - current_track_index);
                    for (0..repeated) |i| {
                        const f = rep.tracks[i % rep.tracks.len];
                        var track: GridTrack = .new(f.min, f.max);
                        var gutter: GridTrack = .gutter(gap);
                        if (rep.count == .auto_fit and !occupancy.isOccupied(axis, current_track_index)) {
                            track.collapse();
                            gutter.collapse();
                        }
                        try tracks.append(gpa, track);
                        try tracks.append(gpa, gutter);
                        current_track_index += 1;
                    }
                    const is_last = current_track_index == counts.len();
                    if (rep.count == .auto_fit and is_last) {
                        var i = tracks.items.len;
                        while (i > 0) {
                            i -= 1;
                            const t = &tracks.items[i];
                            if (t.kind == .track and !t.is_collapsed) break;
                            t.collapse();
                        }
                    }
                },
            },
        };
    }
    const grid_area_tracks: u16 = @intCast(@as(usize, counts.negative_implicit) + counts.explicit - current_track_index);
    try createImplicitTracks(gpa, tracks, counts.positive_implicit + grid_area_tracks, auto_tracks, 0, gap);
    tracks.items[0].collapse();
    tracks.items[tracks.items.len - 1].collapse();
}

fn createImplicitTracks(gpa: Allocator, tracks: *std.ArrayList(GridTrack), count: u16, auto_tracks: []const TrackSizingFunction, offset: usize, gap: Length) Error!void {
    var i: usize = 0;
    while (i < count) : (i += 1) {
        const f: TrackSizingFunction = if (auto_tracks.len == 0) .auto else auto_tracks[(offset + i) % auto_tracks.len];
        try tracks.append(gpa, .new(f.min, f.max));
        try tracks.append(gpa, .gutter(gap));
    }
}

// ---------------------------------------------------------------- implicit grid estimate

/// Origin-zero placements of an item in both axes.
pub const ItemPlacement = struct {
    horizontal: Line(Placement),
    vertical: Line(Placement),

    pub fn get(self: ItemPlacement, axis: AbsoluteAxis) Line(Placement) {
        return if (axis == .horizontal) self.horizontal else self.vertical;
    }
};

pub const Estimate = struct { columns: TrackCounts, rows: TrackCounts };

pub fn computeGridSizeEstimate(explicit_col_count: u16, explicit_row_count: u16, placements: []const ItemPlacement) Estimate {
    var col_min: Oz = 0;
    var col_max: Oz = 0;
    var col_max_span: u16 = 0;
    var row_min: Oz = 0;
    var row_max: Oz = 0;
    var row_max_span: u16 = 0;
    for (placements) |p| {
        const cc = childMinLineMaxLineSpan(p.horizontal);
        const rr = childMinLineMaxLineSpan(p.vertical);
        col_min = @min(col_min, cc.min);
        col_max = @max(col_max, cc.max);
        col_max_span = @max(col_max_span, cc.span);
        row_min = @min(row_min, rr.min);
        row_max = @max(row_max, rr.max);
        row_max_span = @max(row_max_span, rr.span);
    }
    const neg_inline = types.impliedNegativeImplicitTracks(col_min);
    var pos_inline = types.impliedPositiveImplicitTracks(col_max, explicit_col_count);
    const neg_block = types.impliedNegativeImplicitTracks(row_min);
    var pos_block = types.impliedPositiveImplicitTracks(row_max, explicit_row_count);
    if (@as(u32, neg_inline) + explicit_col_count + pos_inline < col_max_span) pos_inline = col_max_span - explicit_col_count - neg_inline;
    if (@as(u32, neg_block) + explicit_row_count + pos_block < row_max_span) pos_block = row_max_span - explicit_row_count - neg_block;
    return .{
        .columns = .{ .negative_implicit = neg_inline, .explicit = explicit_col_count, .positive_implicit = pos_inline },
        .rows = .{ .negative_implicit = neg_block, .explicit = explicit_row_count, .positive_implicit = pos_block },
    };
}

const MinMaxSpan = struct { min: Oz, max: Oz, span: u16 };

fn childMinLineMaxLineSpan(l: Line(Placement)) MinMaxSpan {
    var mn: Oz = 0;
    var mx: Oz = 0;
    switch (l.start) {
        .line => |a| switch (l.end) {
            .line => |b| {
                mn = if (a == b) a else @min(a, b);
                mx = if (a == b) types.ozAdd(a, 1) else @max(a, b);
            },
            .auto => {
                mn = a;
                mx = types.ozAdd(a, 1);
            },
            .span => |s| {
                mn = a;
                mx = types.ozAdd(a, s);
            },
        },
        .auto => if (l.end == .line) {
            mn = types.ozSub(l.end.line, 1);
            mx = l.end.line;
        },
        .span => |s| if (l.end == .line) {
            mn = types.ozSub(l.end.line, s);
            mx = l.end.line;
        },
    }
    const indefinite = l.start != .line and l.end != .line;
    const span: u16 = if (indefinite) types.indefiniteSpan(l) else 1;
    return .{ .min = @max(mn, types.min_oz_line), .max = @min(mx, types.max_oz_line), .span = span };
}

// ---------------------------------------------------------------- placement

fn advancePosition(p: Oz) Oz {
    return p +| 1;
}

fn resolveIndefiniteGridSpan(position: Oz, span: u16) Line(Oz) {
    const clampI16 = struct {
        fn f(v: i32) i16 {
            return @intCast(std.math.clamp(v, std.math.minInt(i16), std.math.maxInt(i16)));
        }
    }.f;
    return .{ .start = clampI16(position), .end = clampI16(@as(i32, position) + span) };
}

/// The placed area of an item (origin-zero lines).
pub const PlacedArea = struct { column: Line(Oz), row: Line(Oz) };

pub fn placeGridItems(matrix: *CellOccupancyMatrix, areas: []PlacedArea, placements: []const ItemPlacement, flow: GridAutoFlow) Error!void {
    const primary_axis = flow.primaryAxis();
    const secondary_axis = primary_axis.otherAxis();
    // 1. Items with definite positions in both axes
    for (areas, placements) |*area, p| {
        if (!(types.ozIsDefinite(p.horizontal) and types.ozIsDefinite(p.vertical))) continue;
        const primary_span = types.resolveDefiniteGridLines(p.get(primary_axis));
        const secondary_span = types.resolveDefiniteGridLines(p.get(secondary_axis));
        try recordGridPlacement(matrix, area, primary_axis, primary_span, secondary_span, .definitely_placed);
    }
    // 2. Items with a definite secondary-axis position only
    for (areas, placements) |*area, p| {
        if (!types.ozIsDefinite(p.get(secondary_axis)) or types.ozIsDefinite(p.get(primary_axis))) continue;
        const spans = placeDefiniteSecondaryAxisItem(matrix, p, flow);
        try recordGridPlacement(matrix, area, primary_axis, spans.primary, spans.secondary, .auto_placed);
    }
    // 4. Remaining items
    const grid_start: [2]Oz = .{ matrix.trackCounts(primary_axis).implicitStartLine(), matrix.trackCounts(secondary_axis).implicitStartLine() };
    var grid_position = grid_start;
    for (areas, placements) |*area, p| {
        if (types.ozIsDefinite(p.get(secondary_axis))) continue;
        const spans = placeIndefinitelyPositionedItem(matrix, p, flow, grid_position);
        try recordGridPlacement(matrix, area, primary_axis, spans.primary, spans.secondary, .auto_placed);
        grid_position = if (flow.isDense()) grid_start else .{ spans.primary.end, spans.secondary.start };
    }
}

const Spans = struct { primary: Line(Oz), secondary: Line(Oz) };

fn placeDefiniteSecondaryAxisItem(matrix: *const CellOccupancyMatrix, p: ItemPlacement, flow: GridAutoFlow) Spans {
    const primary_axis = flow.primaryAxis();
    const secondary_axis = primary_axis.otherAxis();
    const primary_start_line = matrix.trackCounts(primary_axis).implicitStartLine();
    const secondary = types.resolveDefiniteGridLines(p.get(secondary_axis));
    const starting_position = if (flow.isDense()) primary_start_line else (matrix.autoPlacementCursor(primary_axis, secondary.start) orelse primary_start_line);
    const primary_span = types.indefiniteSpan(p.get(primary_axis));
    var position = starting_position;
    while (true) {
        const primary = resolveIndefiniteGridSpan(position, primary_span);
        if (matrix.lineAreaCollisionJump(primary_axis, primary, secondary)) |next| {
            position = next;
        } else return .{ .primary = primary, .secondary = secondary };
    }
}

fn placeIndefinitelyPositionedItem(matrix: *const CellOccupancyMatrix, p: ItemPlacement, flow: GridAutoFlow, grid_position: [2]Oz) Spans {
    const primary_axis = flow.primaryAxis();
    const secondary_axis = primary_axis.otherAxis();
    const primary_style = p.get(primary_axis);
    const secondary_style = p.get(secondary_axis);
    const secondary_span = types.indefiniteSpan(secondary_style);
    const primary_start_line = matrix.trackCounts(primary_axis).implicitStartLine();
    const primary_end_line = matrix.trackCounts(primary_axis).implicitEndLine();
    const secondary_start_line = matrix.trackCounts(secondary_axis).implicitStartLine();
    var primary_idx = grid_position[0];
    var secondary_idx = grid_position[1];
    if (types.ozIsDefinite(primary_style)) {
        const primary = types.resolveDefiniteGridLines(primary_style);
        secondary_idx = if (flow.isDense()) secondary_start_line else if (primary.start < primary_idx) advancePosition(secondary_idx) else secondary_idx;
        while (true) {
            const secondary = resolveIndefiniteGridSpan(secondary_idx, secondary_span);
            if (matrix.lineAreaCollisionJump(secondary_axis, secondary, primary)) |next| {
                secondary_idx = next;
                continue;
            }
            return .{ .primary = primary, .secondary = secondary };
        }
    } else {
        const primary_span = types.indefiniteSpan(primary_style);
        const spans_all = primary_span >= matrix.trackCounts(primary_axis).len();
        while (true) {
            const primary = resolveIndefiniteGridSpan(primary_idx, primary_span);
            const secondary = resolveIndefiniteGridSpan(secondary_idx, secondary_span);
            if (primary.end > primary_end_line) {
                if (primary_idx == primary_start_line) return .{ .primary = primary, .secondary = secondary };
                secondary_idx = advancePosition(secondary_idx);
                primary_idx = primary_start_line;
                continue;
            }
            if (spans_all) {
                if (matrix.occupiedTrackJump(secondary_axis, secondary)) |next| {
                    secondary_idx = next;
                    primary_idx = primary_start_line;
                    continue;
                }
                return .{ .primary = primary, .secondary = secondary };
            }
            if (matrix.lineAreaCollisionJump(primary_axis, primary, secondary)) |next| {
                primary_idx = next;
                continue;
            }
            return .{ .primary = primary, .secondary = secondary };
        }
    }
}

fn clampSpanToLimitedGrid(span: Line(Oz)) Line(Oz) {
    const start = std.math.clamp(span.start, types.min_oz_line, types.max_oz_line - 1);
    const end = std.math.clamp(span.end, start + 1, types.max_oz_line);
    return .{ .start = start, .end = end };
}

fn recordGridPlacement(matrix: *CellOccupancyMatrix, area: *PlacedArea, primary_axis: AbsoluteAxis, primary_in: Line(Oz), secondary_in: Line(Oz), state: types.CellOccupancyState) Error!void {
    const primary = clampSpanToLimitedGrid(primary_in);
    const secondary = clampSpanToLimitedGrid(secondary_in);
    try matrix.markAreaAs(primary_axis, primary, secondary, state);
    if (primary_axis == .horizontal) {
        area.column = primary;
        area.row = secondary;
    } else {
        area.column = secondary;
        area.row = primary;
    }
}
