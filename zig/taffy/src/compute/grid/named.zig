//! Named grid lines and areas (port of taffy/src/compute/grid/types/named.rs).

const std = @import("std");
const Allocator = std.mem.Allocator;
const geo = @import("../../geometry.zig");
const style_mod = @import("../../style.zig");
const tree_mod = @import("../../tree.zig");
const types = @import("types.zig");
const Line = geo.Line;
const Style = style_mod.Style;
const GridPlacement = style_mod.GridPlacement;
const Placement = types.Placement;
const Oz = types.Oz;
const Error = tree_mod.Error;

pub const GridAreaAxis = enum { row, column };
pub const GridAreaEnd = enum { start, end };

/// Sorted, deduplicated 1-based line numbers carrying a name.
pub const LinePositions = std.ArrayList(u32);
pub const NamedGridLinesMap = std.StringHashMapUnmanaged(LinePositions);

pub const AreaLines = struct {
    row_start: u32 = 0,
    row_end: u32 = 0,
    column_start: u32 = 0,
    column_end: u32 = 0,

    fn line(self: *const AreaLines, axis: GridAreaAxis, end: GridAreaEnd) ?u32 {
        const v = self.linePtrConst(axis, end).*;
        return if (v != 0) v else null;
    }
    fn linePtrConst(self: *const AreaLines, axis: GridAreaAxis, end: GridAreaEnd) *const u32 {
        return switch (axis) {
            .row => if (end == .start) &self.row_start else &self.row_end,
            .column => if (end == .start) &self.column_start else &self.column_end,
        };
    }
    fn linePtr(self: *AreaLines, axis: GridAreaAxis, end: GridAreaEnd) *u32 {
        return @constCast(self.linePtrConst(axis, end));
    }
};

pub const GridAreasMap = std.StringHashMapUnmanaged(AreaLines);

pub fn deinitLinesMap(gpa: Allocator, map: *NamedGridLinesMap) void {
    var it = map.valueIterator();
    while (it.next()) |v| v.deinit(gpa);
    map.deinit(gpa);
}

const AreaEdge = struct { name: []const u8, end: GridAreaEnd };

fn splitAreaEdgeName(name: []const u8) ?AreaEdge {
    if (std.mem.endsWith(u8, name, "-start")) return .{ .name = name[0 .. name.len - 6], .end = .start };
    if (std.mem.endsWith(u8, name, "-end")) return .{ .name = name[0 .. name.len - 4], .end = .end };
    return null;
}

fn upsertLineNameMap(gpa: Allocator, map: *NamedGridLinesMap, areas: *GridAreasMap, axis: GridAreaAxis, key: []const u8, value: u32) Error!void {
    var area_line: u32 = 0;
    if (splitAreaEdgeName(key)) |edge| {
        const gop = try areas.getOrPut(gpa, edge.name);
        if (!gop.found_existing) gop.value_ptr.* = .{};
        const e = gop.value_ptr.linePtr(axis, edge.end);
        area_line = e.*;
        e.* = if (e.* == 0) value else @min(e.*, value);
    }
    const gop = try map.getOrPut(gpa, key);
    if (gop.found_existing) {
        try gop.value_ptr.append(gpa, value);
    } else {
        gop.value_ptr.* = .empty;
        errdefer _ = map.remove(key);
        if (area_line != 0) try gop.value_ptr.append(gpa, area_line);
        try gop.value_ptr.append(gpa, value);
    }
}

fn ozLine(line: u32) i32 {
    return @as(i32, @intCast(line)) - 1;
}

/// Resolves named placements in one axis.
pub const AxisResolver = struct {
    lines: *const NamedGridLinesMap,
    areas: *const GridAreasMap,
    axis: GridAreaAxis,
    explicit_track_count: u16,

    fn areaLine(self: AxisResolver, area_name: []const u8, end: GridAreaEnd) ?u32 {
        const a = self.areas.getPtr(area_name) orelse return null;
        return a.line(self.axis, end);
    }

    pub fn resolveLineNames(self: AxisResolver, line: Line(GridPlacement)) Line(Placement) {
        const start: GridPlacement = switch (line.start) {
            .named_line => |n| .{ .line = self.findNamedLine(n.name, n.index, .start) },
            else => line.start,
        };
        const end: GridPlacement = switch (line.end) {
            .named_line => |n| .{ .line = self.findNamedLine(n.name, n.index, .end) },
            else => line.end,
        };
        if (start == .line and start.line != 0 and end == .named_span) {
            const after_start = types.ozAdd(types.gridLineToOz(start.line, self.explicit_track_count), 1);
            var buf: [1]u32 = undefined;
            const end_line = self.nthLineForwards(self.linesNamed(end.named_span.name, &buf), after_start, @max(end.named_span.count, 1));
            return .{ .start = .{ .line = start.line }, .end = .{ .line = types.ozToGridLine(end_line, self.explicit_track_count) } };
        }
        if (start == .named_span and end == .line and end.line != 0) {
            const before_end = types.ozSub(types.gridLineToOz(end.line, self.explicit_track_count), 1);
            var buf: [1]u32 = undefined;
            const start_line = self.nthLineBackwards(self.linesNamed(start.named_span.name, &buf), before_end, @max(start.named_span.count, 1));
            return .{ .start = .{ .line = types.ozToGridLine(start_line, self.explicit_track_count) }, .end = .{ .line = end.line } };
        }
        return .{ .start = toNonNamed(start), .end = toNonNamed(end) };
    }

    fn toNonNamed(p: GridPlacement) Placement {
        return switch (p) {
            .auto => .auto,
            .line => |l| .{ .line = l },
            .span => |s| .{ .span = s },
            .named_span => .{ .span = 1 },
            .named_line => unreachable,
        };
    }

    fn findNamedLine(self: AxisResolver, name: []const u8, idx: i16, end: GridAreaEnd) i16 {
        if (idx == 0) {
            if (self.areaLine(name, end)) |first_line| {
                return types.ozToGridLine(types.ozClamped(ozLine(first_line)), self.explicit_track_count);
            }
        }
        var buf: [1]u32 = undefined;
        const lines = self.linesNamed(name, &buf);
        const line = if (idx >= 0)
            self.nthLineForwards(lines, 0, @max(@as(i32, idx), 1))
        else
            self.nthLineBackwards(lines, self.lastExplicitLine(), -@as(i32, idx));
        return types.ozToGridLine(line, self.explicit_track_count);
    }

    fn linesNamed(self: AxisResolver, name: []const u8, buf: *[1]u32) []const u32 {
        if (self.lines.getPtr(name)) |l| return l.items;
        const edge = splitAreaEdgeName(name) orelse return &.{};
        buf[0] = self.areaLine(edge.name, edge.end) orelse return &.{};
        return buf[0..1];
    }

    fn lastExplicitLine(self: AxisResolver) Oz {
        return @intCast(self.explicit_track_count);
    }

    fn nthLineForwards(self: AxisResolver, all: []const u32, first_line_in: Oz, n: i32) Oz {
        const first_line: i32 = @max(first_line_in, 0);
        var p: usize = 0;
        while (p < all.len and ozLine(all[p]) < first_line) p += 1;
        const lines = all[p..];
        const idx: usize = @intCast(n - 1);
        const line: i32 = if (idx < lines.len)
            ozLine(lines[idx])
        else
            @max(first_line, @as(i32, self.lastExplicitLine()) + 1) + (n - @as(i32, @intCast(lines.len))) - 1;
        return types.ozClamped(line);
    }

    fn nthLineBackwards(self: AxisResolver, all: []const u32, last_line_in: Oz, n: i32) Oz {
        const last_line: i32 = @min(last_line_in, self.lastExplicitLine());
        var p: usize = 0;
        while (p < all.len and ozLine(all[p]) <= last_line) p += 1;
        const lines = all[0..p];
        const nn: usize = @intCast(n);
        const line: i32 = if (lines.len >= nn)
            ozLine(lines[lines.len - nn])
        else
            @min(last_line, -1) - (n - @as(i32, @intCast(lines.len))) + 1;
        return types.ozClamped(line);
    }
};

const NamePair = struct { line: u32, name: []const u8 };

pub const NamedLineResolver = struct {
    gpa: Allocator,
    row_lines: NamedGridLinesMap = .empty,
    column_lines: NamedGridLinesMap = .empty,
    areas: GridAreasMap = .empty,
    area_column_count: u16 = 0,
    area_row_count: u16 = 0,
    explicit_column_count: u16 = 0,
    explicit_row_count: u16 = 0,
    column_line_name_pairs: std.ArrayList(NamePair) = .empty,
    row_line_name_pairs: std.ArrayList(NamePair) = .empty,

    pub fn init(gpa: Allocator, st: *const Style, column_auto_repetitions: u16, row_auto_repetitions: u16) Error!NamedLineResolver {
        var r: NamedLineResolver = .{ .gpa = gpa };
        errdefer r.deinit();
        if (st.grid_template_areas) |ta| {
            r.area_column_count = ta.column_count;
            r.area_row_count = ta.row_count;
            for (ta.areas) |area| {
                try r.areas.put(gpa, area.name, .{
                    .row_start = area.row_start,
                    .row_end = area.row_end,
                    .column_start = area.column_start,
                    .column_end = area.column_end,
                });
            }
        }
        try r.collectAxis(st.grid_template_columns, st.grid_template_column_names, column_auto_repetitions, .column);
        try r.collectAxis(st.grid_template_rows, st.grid_template_row_names, row_auto_repetitions, .row);
        inline for (.{ &r.column_lines, &r.row_lines }) |map| {
            var it = map.valueIterator();
            while (it.next()) |lines| {
                std.mem.sort(u32, lines.items, {}, std.sort.asc(u32));
                // dedup
                var w: usize = 0;
                for (lines.items, 0..) |v, i| {
                    if (i == 0 or v != lines.items[w - 1]) {
                        lines.items[w] = v;
                        w += 1;
                    }
                }
                lines.shrinkRetainingCapacity(w);
            }
        }
        return r;
    }

    fn collectAxis(r: *NamedLineResolver, tracks: []const style_mod.GridTemplateComponent, names: []const []const []const u8, auto_repetitions: u16, axis: GridAreaAxis) Error!void {
        const gpa = r.gpa;
        const map = if (axis == .column) &r.column_lines else &r.row_lines;
        const pairs = if (axis == .column) &r.column_line_name_pairs else &r.row_line_name_pairs;
        var current_line: u32 = 0;
        var track_idx: usize = 0;
        // `names` may be empty (no names between the tracks); names inside `repeat()` still count.
        var line_count = names.len;
        if (line_count == 0) {
            for (tracks) |t| switch (t) {
                .repeat => |rep| if (rep.line_names.len > 0) {
                    line_count = tracks.len + 1;
                },
                .single => {},
            };
        }
        for (0..line_count) |line_index| {
            const line_names: []const []const u8 = if (line_index < names.len) names[line_index] else &.{};
            current_line += 1;
            for (line_names) |name| {
                try pairs.append(gpa, .{ .line = current_line, .name = name });
                try upsertLineNameMap(gpa, map, &r.areas, axis, name, current_line);
            }
            const next = if (track_idx < tracks.len) tracks[track_idx] else null;
            track_idx += 1;
            if (next) |comp| switch (comp) {
                .single => {},
                .repeat => |repeat| {
                    const repeat_count: u16 = switch (repeat.count) {
                        .count => |c| c,
                        .auto_fill, .auto_fit => auto_repetitions,
                    };
                    const line_name_set_count: u32 = @intCast(repeat.line_names.len);
                    const lines_per_repetition: u32 = repeat.trackCount();
                    std.debug.assert(line_name_set_count == 0 or line_name_set_count == lines_per_repetition + 1);
                    var k: u16 = 0;
                    while (k < repeat_count) : (k += 1) {
                        for (repeat.line_names, 0..) |set, off| {
                            const line = current_line + @as(u32, @intCast(off));
                            for (set) |name| {
                                try pairs.append(gpa, .{ .line = line, .name = name });
                                try upsertLineNameMap(gpa, map, &r.areas, axis, name, line);
                            }
                        }
                        current_line += lines_per_repetition;
                        if (current_line > types.max_grid_tracks) break;
                    }
                    if (repeat_count > 0) current_line -|= 1;
                },
            };
        }
    }

    pub fn deinit(r: *NamedLineResolver) void {
        deinitLinesMap(r.gpa, &r.row_lines);
        deinitLinesMap(r.gpa, &r.column_lines);
        r.areas.deinit(r.gpa);
        r.column_line_name_pairs.deinit(r.gpa);
        r.row_line_name_pairs.deinit(r.gpa);
    }

    pub fn detailedLineNames(r: *const NamedLineResolver, axis: geo.AbsoluteAxis) Error!GridLineNames {
        const pairs = if (axis == .horizontal) r.column_line_name_pairs.items else r.row_line_name_pairs.items;
        const explicit_track_count = if (axis == .horizontal) r.explicit_column_count else r.explicit_row_count;
        if (pairs.len == 0) return .{};
        const gpa = r.gpa;
        const sorted = try gpa.dupe(NamePair, pairs);
        defer gpa.free(sorted);
        std.mem.sort(NamePair, sorted, {}, struct {
            fn lt(_: void, a: NamePair, b: NamePair) bool {
                return a.line < b.line;
            }
        }.lt);
        const line_count: usize = @as(usize, explicit_track_count) + 1;
        var names: GridLineNames = .{};
        errdefer names.deinit(gpa);
        try names.offsets.append(gpa, 0);
        var pi: usize = 0;
        var line: u32 = 1;
        while (line <= line_count) : (line += 1) {
            try names.offsets.append(gpa, @intCast(names.names.items.len));
            while (pi < sorted.len and sorted[pi].line == line) : (pi += 1) {
                if (!names.currentLineContains(sorted[pi].name)) {
                    try names.names.append(gpa, sorted[pi].name);
                    names.offsets.items[names.offsets.items.len - 1] = @intCast(names.names.items.len);
                }
            }
        }
        return names;
    }

    pub fn axisResolver(r: *const NamedLineResolver, axis: GridAreaAxis) AxisResolver {
        return .{
            .lines = if (axis == .row) &r.row_lines else &r.column_lines,
            .areas = &r.areas,
            .axis = axis,
            .explicit_track_count = if (axis == .row) r.explicit_row_count else r.explicit_column_count,
        };
    }
    pub fn resolveRowNames(r: *const NamedLineResolver, line: Line(GridPlacement)) Line(Placement) {
        return r.axisResolver(.row).resolveLineNames(line);
    }
    pub fn resolveColumnNames(r: *const NamedLineResolver, line: Line(GridPlacement)) Line(Placement) {
        return r.axisResolver(.column).resolveLineNames(line);
    }

    /// Move the line maps into the detailed line names and return the areas (the resolver is
    /// left empty).
    pub fn populateDetailedLineResolvers(r: *NamedLineResolver, rows: *GridLineNames, columns: *GridLineNames) GridAreasMap {
        rows.resolver = r.row_lines;
        columns.resolver = r.column_lines;
        r.row_lines = .empty;
        r.column_lines = .empty;
        const areas = r.areas;
        r.areas = .empty;
        return areas;
    }
};

/// The names of each line of the explicit grid (Taffy's `GridLineNames`).
pub const GridLineNames = struct {
    names: std.ArrayList([]const u8) = .empty,
    offsets: std.ArrayList(u32) = .empty,
    resolver: NamedGridLinesMap = .empty,

    pub fn deinit(self: *GridLineNames, gpa: Allocator) void {
        self.names.deinit(gpa);
        self.offsets.deinit(gpa);
        deinitLinesMap(gpa, &self.resolver);
    }
    fn currentLineContains(self: *const GridLineNames, name: []const u8) bool {
        for (self.line(self.lineCount() -% 1)) |n| if (std.mem.eql(u8, n, name)) return true;
        return false;
    }
    pub fn isEmpty(self: *const GridLineNames) bool {
        return self.names.items.len == 0;
    }
    pub fn lineCount(self: *const GridLineNames) usize {
        return self.offsets.items.len -| 1;
    }
    pub fn line(self: *const GridLineNames, index: usize) []const []const u8 {
        const o = self.offsets.items;
        if (index >= o.len or index + 1 >= o.len) return &.{};
        return self.names.items[o[index]..o[index + 1]];
    }
    pub fn resolveLineNames(self: *const GridLineNames, l: Line(GridPlacement), areas: *const GridAreasMap, axis: GridAreaAxis, explicit_track_count: u16) Line(Placement) {
        const ar: AxisResolver = .{ .lines = &self.resolver, .areas = areas, .axis = axis, .explicit_track_count = explicit_track_count };
        return ar.resolveLineNames(l);
    }
};
