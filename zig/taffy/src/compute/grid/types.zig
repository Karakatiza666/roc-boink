//! Grid coordinates, track counts, tracks and the cell occupancy matrix (port of
//! taffy/src/compute/grid/types/{coordinates,grid_track_counts,grid_track,cell_occupancy}.rs
//! and the placement helpers of taffy/src/style/grid.rs).

const std = @import("std");
const Allocator = std.mem.Allocator;
const geo = @import("../../geometry.zig");
const style_mod = @import("../../style.zig");
const tree_mod = @import("../../tree.zig");
const Line = geo.Line;
const Length = style_mod.Length;
const Error = tree_mod.Error;
const AbsoluteAxis = geo.AbsoluteAxis;

pub const max_grid_tracks: u16 = 10_000;
pub const min_oz_line: i16 = -@as(i16, @intCast(max_grid_tracks));
pub const max_oz_line: i16 = @intCast(max_grid_tracks);

// ---------------------------------------------------------------- coordinates

/// An origin-zero line: 0 is the start edge of the explicit grid, negative lines are implicit
/// lines before it.
pub const Oz = i16;

pub fn ozClamped(line: i32) Oz {
    return @intCast(std.math.clamp(line, min_oz_line, max_oz_line));
}

/// A CSS grid line (1-based, negative counts from the end of the explicit grid) to origin-zero.
pub fn gridLineToOz(line: i16, explicit_track_count: u16) Oz {
    const explicit_line_count: i32 = @as(i32, explicit_track_count) + 1;
    const oz: i32 = if (line > 0) @as(i32, line) - 1 else if (line < 0) @as(i32, line) + explicit_line_count else unreachable;
    return ozClamped(oz);
}

pub fn ozToGridLine(line: Oz, explicit_track_count: u16) i16 {
    const explicit_line_count: i32 = @as(i32, explicit_track_count) + 1;
    if (line >= 0) return line + 1;
    return @intCast(@as(i32, line) - explicit_line_count);
}

pub fn ozAdd(line: Oz, n: anytype) Oz {
    return @intCast(@as(i32, line) + @as(i32, @intCast(n)));
}
pub fn ozSub(line: Oz, n: anytype) Oz {
    return @intCast(@as(i32, line) - @as(i32, @intCast(n)));
}

pub fn ozSpan(l: Line(Oz)) u16 {
    return @intCast(@max(@as(i32, l.end) - @as(i32, l.start), 0));
}

pub fn impliedNegativeImplicitTracks(line: Oz) u16 {
    return if (line < 0) @abs(line) else 0;
}
pub fn impliedPositiveImplicitTracks(line: Oz, explicit_track_count: u16) u16 {
    return if (line > @as(i32, explicit_track_count)) @as(u16, @intCast(line)) - explicit_track_count else 0;
}

pub const TrackCounts = struct {
    negative_implicit: u16 = 0,
    explicit: u16 = 0,
    positive_implicit: u16 = 0,

    pub fn len(self: TrackCounts) usize {
        return @as(usize, self.negative_implicit) + self.explicit + self.positive_implicit;
    }
    pub fn implicitStartLine(self: TrackCounts) Oz {
        return -@as(i16, @intCast(self.negative_implicit));
    }
    pub fn implicitEndLine(self: TrackCounts) Oz {
        return @intCast(@as(u32, self.explicit) + self.positive_implicit);
    }
    pub fn ozLineToNextTrack(self: TrackCounts, index: Oz) i16 {
        return @intCast(@as(i32, index) + self.negative_implicit);
    }
    pub fn trackToPrevOzLine(self: TrackCounts, index: u16) Oz {
        return @intCast(@as(i32, index) - self.negative_implicit);
    }
    /// Index of the line in the tracks vector (which interleaves gutters and tracks), if in range.
    pub fn tryTrackVecIndex(self: TrackCounts, line: Oz) ?usize {
        if (line < -@as(i32, self.negative_implicit)) return null;
        if (line > @as(i32, self.explicit) + self.positive_implicit) return null;
        return 2 * @as(usize, @intCast(@as(i32, line) + self.negative_implicit));
    }
    pub fn trackVecIndex(self: TrackCounts, line: Oz) usize {
        return self.tryTrackVecIndex(line) orelse unreachable;
    }
};

// ---------------------------------------------------------------- placements

/// A placement after named lines are resolved: `line` is a CSS grid line (non-named
/// placement) or an origin-zero line (origin-zero placement), depending on context.
pub const Placement = union(enum) {
    auto,
    line: i16,
    span: u16,
};

pub fn placementIsDefiniteNonNamed(l: Line(Placement)) bool {
    if (l.start == .line and l.start.line != 0) return true;
    if (l.end == .line and l.end.line != 0) return true;
    return false;
}

fn placementToOz(p: Placement, explicit_track_count: u16) Placement {
    return switch (p) {
        .auto => .auto,
        .span => |s| .{ .span = std.math.clamp(s, 1, max_grid_tracks) },
        .line => |l| if (l == 0) .auto else .{ .line = gridLineToOz(l, explicit_track_count) },
    };
}

/// Non-named placement (CSS lines) to origin-zero placement.
pub fn intoOriginZero(l: Line(Placement), explicit_track_count: u16) Line(Placement) {
    return .{ .start = placementToOz(l.start, explicit_track_count), .end = placementToOz(l.end, explicit_track_count) };
}

pub fn ozIsDefinite(l: Line(Placement)) bool {
    return l.start == .line or l.end == .line;
}

pub fn indefiniteSpan(l: Line(Placement)) u16 {
    return switch (l.start) {
        .line => switch (l.end) {
            .auto => 1,
            .span => |s| s,
            .line => unreachable,
        },
        .auto => switch (l.end) {
            .line, .auto => 1,
            .span => |s| s,
        },
        .span => |s| s,
    };
}

pub fn resolveDefiniteGridLines(l: Line(Placement)) Line(Oz) {
    switch (l.start) {
        .line => |a| switch (l.end) {
            .line => |b| {
                if (a == b) return .{ .start = a, .end = ozAdd(a, 1) };
                return .{ .start = @min(a, b), .end = @max(a, b) };
            },
            .span => |s| return .{ .start = a, .end = ozAdd(a, s) },
            .auto => return .{ .start = a, .end = ozAdd(a, 1) },
        },
        .span => |s| switch (l.end) {
            .line => |b| return .{ .start = ozSub(b, s), .end = b },
            else => unreachable,
        },
        .auto => switch (l.end) {
            .line => |b| return .{ .start = ozSub(b, 1), .end = b },
            else => unreachable,
        },
    }
}

pub fn resolveAbsolutelyPositionedGridTracks(l: Line(Placement)) Line(?Oz) {
    switch (l.start) {
        .line => |a| switch (l.end) {
            .line => |b| {
                if (a == b) return .{ .start = a, .end = ozAdd(a, 1) };
                return .{ .start = @min(a, b), .end = @max(a, b) };
            },
            .span => |s| return .{ .start = a, .end = ozAdd(a, s) },
            .auto => return .{ .start = a, .end = null },
        },
        .span => |s| switch (l.end) {
            .line => |b| return .{ .start = ozSub(b, s), .end = b },
            else => return .{ .start = null, .end = null },
        },
        .auto => switch (l.end) {
            .line => |b| return .{ .start = null, .end = b },
            else => return .{ .start = null, .end = null },
        },
    }
}

// ---------------------------------------------------------------- tracks

pub const GridTrackKind = enum { track, gutter };

pub const GridTrack = struct {
    kind: GridTrackKind,
    is_collapsed: bool = false,
    min_track_sizing_function: Length,
    max_track_sizing_function: Length,
    offset: f32 = 0,
    base_size: f32 = 0,
    growth_limit: f32 = 0,
    content_alignment_adjustment: f32 = 0,
    item_incurred_increase: f32 = 0,
    base_size_planned_increase: f32 = 0,
    growth_limit_planned_increase: f32 = 0,
    infinitely_growable: bool = false,
    fit_content_limit: f32 = std.math.inf(f32),

    pub fn new(min: Length, max: Length) GridTrack {
        return .{ .kind = .track, .min_track_sizing_function = min, .max_track_sizing_function = max };
    }
    /// A gutter of the gap size (`From<LengthPercentage>` for both track functions).
    pub fn gutter(size: Length) GridTrack {
        return .{ .kind = .gutter, .min_track_sizing_function = size, .max_track_sizing_function = size };
    }
    pub fn collapse(self: *GridTrack) void {
        self.is_collapsed = true;
        self.min_track_sizing_function = .zero;
        self.max_track_sizing_function = .zero;
        self.fit_content_limit = std.math.inf(f32);
    }
    pub fn isFlexible(self: *const GridTrack) bool {
        return self.max_track_sizing_function.isFr();
    }
    pub fn usesPercentage(self: *const GridTrack) bool {
        return self.min_track_sizing_function.usesPercentage() or self.max_track_sizing_function.usesPercentage();
    }
    pub fn hasIntrinsicSizingFunction(self: *const GridTrack) bool {
        return self.min_track_sizing_function.isIntrinsic() or self.max_track_sizing_function.isIntrinsic();
    }
    pub fn resolveFitContentLimit(self: *GridTrack, axis_inner_node_size: ?f32, c: style_mod.Calc) void {
        self.fit_content_limit = self.max_track_sizing_function.fitContentLimit(axis_inner_node_size, c) orelse std.math.inf(f32);
    }
    pub fn fitContentLimitedGrowthLimit(self: *const GridTrack) f32 {
        return geo.fmin(self.growth_limit, self.fit_content_limit);
    }
    pub fn flexFactor(self: *const GridTrack) f32 {
        return self.max_track_sizing_function.frValue();
    }
};

// ---------------------------------------------------------------- cell occupancy

pub const CellOccupancyState = enum { unoccupied, definitely_placed, auto_placed };

const Interval = struct {
    start: i16,
    end: i16,
    state: CellOccupancyState,

    fn overlaps(self: Interval, start: i16, end: i16) bool {
        return self.start < end and self.end > start;
    }
};

/// The occupied ranges of one track (in origin-zero coordinates of the other axis).
const TrackIntervals = struct {
    intervals: std.ArrayList(Interval) = .empty,
    auto_placement_cursor: ?Oz = null,

    fn deinit(self: *TrackIntervals, gpa: Allocator) void {
        self.intervals.deinit(gpa);
    }
    fn isEmpty(self: *const TrackIntervals) bool {
        return self.intervals.items.len == 0;
    }
    fn paint(self: *TrackIntervals, gpa: Allocator, start: i16, end: i16, state: CellOccupancyState) Error!void {
        if (start >= end) return;
        const items = self.intervals.items;
        if (items.len == 0) {
            try self.intervals.append(gpa, .{ .start = start, .end = end, .state = state });
            return;
        }
        const last = &items[items.len - 1];
        if (last.end <= start) {
            if (last.state == state and last.end == start) {
                last.end = end;
            } else {
                try self.intervals.append(gpa, .{ .start = start, .end = end, .state = state });
            }
            return;
        }
        var result: std.ArrayList(Interval) = .empty;
        errdefer result.deinit(gpa);
        for (items) |iv| {
            if (iv.end <= start) {
                try result.append(gpa, iv);
            } else if (iv.start < start) {
                try result.append(gpa, .{ .start = iv.start, .end = start, .state = iv.state });
            }
        }
        if (result.items.len > 0 and result.items[result.items.len - 1].state == state and result.items[result.items.len - 1].end == start) {
            result.items[result.items.len - 1].end = end;
        } else {
            try result.append(gpa, .{ .start = start, .end = end, .state = state });
        }
        for (items) |iv| {
            var trimmed: Interval = undefined;
            if (iv.start >= end) {
                trimmed = iv;
            } else if (iv.end > end) {
                trimmed = .{ .start = end, .end = iv.end, .state = iv.state };
            } else continue;
            const l = &result.items[result.items.len - 1];
            if (l.state == trimmed.state and l.end == trimmed.start) {
                l.end = trimmed.end;
            } else {
                try result.append(gpa, trimmed);
            }
        }
        self.intervals.deinit(gpa);
        self.intervals = result;
    }
    fn collisionExtent(self: *const TrackIntervals, start: i16, end: i16) ?i16 {
        var i = self.intervals.items.len;
        while (i > 0) {
            i -= 1;
            const iv = self.intervals.items[i];
            if (!(iv.end > start)) break;
            if (iv.overlaps(start, end)) return iv.end - 1;
        }
        return null;
    }
};

pub const CellOccupancyMatrix = struct {
    gpa: Allocator,
    columns: TrackCounts,
    rows: TrackCounts,
    row_intervals: std.ArrayList(TrackIntervals) = .empty,
    column_intervals: std.ArrayList(TrackIntervals) = .empty,

    pub fn init(gpa: Allocator, columns: TrackCounts, rows: TrackCounts) Error!CellOccupancyMatrix {
        var m: CellOccupancyMatrix = .{ .gpa = gpa, .columns = columns, .rows = rows };
        errdefer m.deinit();
        try m.row_intervals.appendNTimes(gpa, .{}, rows.len());
        try m.column_intervals.appendNTimes(gpa, .{}, columns.len());
        return m;
    }
    pub fn deinit(self: *CellOccupancyMatrix) void {
        for (self.row_intervals.items) |*t| t.deinit(self.gpa);
        for (self.column_intervals.items) |*t| t.deinit(self.gpa);
        self.row_intervals.deinit(self.gpa);
        self.column_intervals.deinit(self.gpa);
    }
    fn trackLists(self: *const CellOccupancyMatrix, axis: AbsoluteAxis) []const TrackIntervals {
        return if (axis == .horizontal) self.column_intervals.items else self.row_intervals.items;
    }
    pub fn trackCounts(self: *const CellOccupancyMatrix, axis: AbsoluteAxis) TrackCounts {
        return if (axis == .horizontal) self.columns else self.rows;
    }
    fn prepend(gpa: Allocator, list: *std.ArrayList(TrackIntervals), n: usize) Error!void {
        var i: usize = 0;
        while (i < n) : (i += 1) try list.insert(gpa, 0, .{});
    }
    fn expandToFitRange(self: *CellOccupancyMatrix, row_span: Line(Oz), col_span: Line(Oz)) Error!void {
        const req_negative_rows: i32 = @max(-@as(i32, self.rows.negative_implicit) - row_span.start, 0);
        const req_positive_rows: i32 = @max(@as(i32, row_span.end) - self.rows.implicitEndLine(), 0);
        const req_negative_cols: i32 = @max(-@as(i32, self.columns.negative_implicit) - col_span.start, 0);
        const req_positive_cols: i32 = @max(@as(i32, col_span.end) - self.columns.implicitEndLine(), 0);
        if (req_negative_rows > 0) try prepend(self.gpa, &self.row_intervals, @intCast(req_negative_rows));
        if (req_positive_rows > 0) try self.row_intervals.appendNTimes(self.gpa, .{}, @intCast(req_positive_rows));
        if (req_negative_cols > 0) try prepend(self.gpa, &self.column_intervals, @intCast(req_negative_cols));
        if (req_positive_cols > 0) try self.column_intervals.appendNTimes(self.gpa, .{}, @intCast(req_positive_cols));
        self.rows.negative_implicit += @intCast(req_negative_rows);
        self.rows.positive_implicit += @intCast(req_positive_rows);
        self.columns.negative_implicit += @intCast(req_negative_cols);
        self.columns.positive_implicit += @intCast(req_positive_cols);
    }
    pub fn markAreaAs(self: *CellOccupancyMatrix, primary_axis: AbsoluteAxis, primary_span: Line(Oz), secondary_span: Line(Oz), value: CellOccupancyState) Error!void {
        const row_span = if (primary_axis == .horizontal) secondary_span else primary_span;
        const column_span = if (primary_axis == .horizontal) primary_span else secondary_span;
        try self.expandToFitRange(row_span, column_span);
        if (value == .auto_placed and primary_span.start < primary_span.end and secondary_span.start < secondary_span.end) {
            self.advanceAutoPlacementCursor(primary_axis, secondary_span.start, primary_span.end);
        }
        const row_start = self.rows.ozLineToNextTrack(row_span.start);
        const row_end = self.rows.ozLineToNextTrack(row_span.end);
        const col_start = self.columns.ozLineToNextTrack(column_span.start);
        const col_end = self.columns.ozLineToNextTrack(column_span.end);
        var r = row_start;
        while (r < row_end) : (r += 1) try self.row_intervals.items[@intCast(r)].paint(self.gpa, column_span.start, column_span.end, value);
        var cidx = col_start;
        while (cidx < col_end) : (cidx += 1) try self.column_intervals.items[@intCast(cidx)].paint(self.gpa, row_span.start, row_span.end, value);
    }
    pub fn lineAreaCollisionJump(self: *const CellOccupancyMatrix, primary_axis: AbsoluteAxis, primary_span: Line(Oz), secondary_span: Line(Oz)) ?Oz {
        const lists = self.trackLists(primary_axis.otherAxis());
        const counts = self.trackCounts(primary_axis.otherAxis());
        const s_start = @max(counts.ozLineToNextTrack(secondary_span.start), 0);
        const s_end = @min(counts.ozLineToNextTrack(secondary_span.end), @as(i32, @intCast(lists.len)));
        var extent: ?i16 = null;
        var i: i32 = s_start;
        while (i < s_end) : (i += 1) {
            const cell = lists[@intCast(i)].collisionExtent(primary_span.start, primary_span.end) orelse continue;
            extent = if (extent) |best| @max(best, cell) else cell;
        }
        return if (extent) |cell| cell + 1 else null;
    }
    pub fn occupiedTrackJump(self: *const CellOccupancyMatrix, axis: AbsoluteAxis, span: Line(Oz)) ?Oz {
        const counts = self.trackCounts(axis);
        const lists = self.trackLists(axis);
        const start: i32 = @max(counts.ozLineToNextTrack(span.start), 0);
        const end: i32 = @min(counts.ozLineToNextTrack(span.end), @as(i32, @intCast(lists.len)));
        var i = end;
        while (i > start) {
            i -= 1;
            if (!lists[@intCast(i)].isEmpty()) return counts.trackToPrevOzLine(@intCast(i)) + 1;
        }
        return null;
    }
    pub fn rowIsOccupied(self: *const CellOccupancyMatrix, index: usize) bool {
        const lists = self.row_intervals.items;
        return index < lists.len and !lists[index].isEmpty();
    }
    pub fn columnIsOccupied(self: *const CellOccupancyMatrix, index: usize) bool {
        const lists = self.column_intervals.items;
        return index < lists.len and !lists[index].isEmpty();
    }
    pub fn isOccupied(self: *const CellOccupancyMatrix, axis: AbsoluteAxis, index: usize) bool {
        return if (axis == .horizontal) self.columnIsOccupied(index) else self.rowIsOccupied(index);
    }
    pub fn autoPlacementCursor(self: *const CellOccupancyMatrix, track_type: AbsoluteAxis, start_at: Oz) ?Oz {
        const counts = self.trackCounts(track_type.otherAxis());
        const idx = counts.ozLineToNextTrack(start_at);
        const lists = self.trackLists(track_type.otherAxis());
        if (idx < 0 or idx >= lists.len) return null;
        return lists[@intCast(idx)].auto_placement_cursor;
    }
    fn advanceAutoPlacementCursor(self: *CellOccupancyMatrix, primary_axis: AbsoluteAxis, secondary_start: Oz, primary_end: Oz) void {
        const idx: usize = @intCast(self.trackCounts(primary_axis.otherAxis()).ozLineToNextTrack(secondary_start));
        const tracks = if (primary_axis == .horizontal) self.row_intervals.items else self.column_intervals.items;
        const cursor = &tracks[idx].auto_placement_cursor;
        cursor.* = if (cursor.*) |c| @max(c, primary_end) else primary_end;
    }
};
