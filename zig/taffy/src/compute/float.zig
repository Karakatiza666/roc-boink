//! Float placement within a block formatting context (port of taffy/src/compute/float.rs).

const std = @import("std");
const Allocator = std.mem.Allocator;
const geo = @import("../geometry.zig");
const style_mod = @import("../style.zig");
const tree_mod = @import("../tree.zig");
const fmax = geo.fmax;
const fmin = geo.fmin;
const FloatInsets = geo.FloatInsets;
const FloatDirection = style_mod.FloatDirection;
const Clear = style_mod.Clear;
const Point = geo.Point;
const Size = geo.Size;
const Error = tree_mod.Error;

pub const fit_tolerance: f32 = 0.001;
const inf = std.math.inf(f32);

pub const ContentSlot = struct {
    segment_id: ?usize = null,
    x: f32 = 0,
    y: f32 = 0,
    width: f32 = 0,
    height: f32 = 0,
};

pub const BfcSlot = struct {
    segment_id: ?usize = null,
    x: f32 = 0,
    y: f32 = 0,
    border_width: f32 = 0,
    stretch_width: f32 = 0,
    height: f32 = 0,
};

pub const PlacedFloatedBox = struct {
    id: u64,
    width: f32,
    height: f32,
    x_inset: f32,
    y: f32,
};

const Range = struct {
    start: f32,
    end: f32,
    fn contains(self: Range, v: f32) bool {
        return v >= self.start and v < self.end;
    }
};

const IdxRange = struct { start: usize = 0, end: usize = 0 };

const Segment = struct {
    y: Range,
    insets: FloatInsets,
    has_float: [2]bool,

    fn fitsFloatWidth(self: *const Segment, floated_box: Size(f32), direction: FloatDirection, bfc_width: f32, cb_insets: FloatInsets) bool {
        return floatFitsHorizontally(floated_box.width, direction, bfc_width, self.insets, cb_insets);
    }
    fn unionWith(self: *Segment, other: *const Segment) void {
        self.insets = self.insets.max(other.insets);
        self.has_float = .{ self.has_float[0] or other.has_float[0], self.has_float[1] or other.has_float[1] };
    }
    fn isNarrowerThan(self: *const Segment, other: *const Segment) bool {
        return self.insets.left > other.insets.left or self.insets.right > other.insets.right or
            (self.has_float[0] and !other.has_float[0]) or (self.has_float[1] and !other.has_float[1]);
    }
};

fn floatFitsHorizontally(width: f32, direction: FloatDirection, bfc_width: f32, float_insets: FloatInsets, cb_insets: FloatInsets) bool {
    const lead = direction;
    const trail = direction.opposite();
    const x_inset = fmax(float_insets.get(lead), cb_insets.get(lead));
    const fits_opposite_floats = float_insets.get(trail) == 0 or x_inset + width <= bfc_width - float_insets.get(trail) + fit_tolerance;
    const fits_containing_block = float_insets.get(lead) == 0 or x_inset + width <= bfc_width - cb_insets.get(trail) + fit_tolerance;
    return fits_opposite_floats and fits_containing_block;
}

const FloatFitter = struct {
    bfc_width: f32,
    slot_height: f64,
    float_insets: FloatInsets = .zero,
    cb_insets: FloatInsets,

    fn unionInsets(self: *FloatFitter, insets: FloatInsets) void {
        self.float_insets = self.float_insets.max(insets);
    }
    fn placedInset(self: *const FloatFitter, direction: FloatDirection) f32 {
        return fmax(self.float_insets.get(direction), self.cb_insets.get(direction));
    }
    fn fitsHorizontally(self: *const FloatFitter, width: f32, direction: FloatDirection) bool {
        return floatFitsHorizontally(width, direction, self.bfc_width, self.float_insets, self.cb_insets);
    }
    fn addHeight(self: *FloatFitter, height: f32) void {
        self.slot_height += @as(f64, height);
    }
    fn fitsVertically(self: *const FloatFitter, height: f32) bool {
        return self.slot_height >= @as(f64, height);
    }
};

pub const FloatContext = struct {
    gpa: Allocator,
    available_width: f32 = 0,
    has_floats_: bool = false,
    left_floats: std.ArrayList(PlacedFloatedBox) = .empty,
    right_floats: std.ArrayList(PlacedFloatedBox) = .empty,
    segments: std.ArrayList(Segment) = .empty,
    last_placed_floats: [2]IdxRange = .{ .{}, .{} },
    clear_bottoms: [2]?f32 = .{ null, null },
    float_ceiling: ?f32 = null,

    pub fn init(gpa: Allocator) FloatContext {
        return .{ .gpa = gpa };
    }
    pub fn deinit(self: *FloatContext) void {
        self.left_floats.deinit(self.gpa);
        self.right_floats.deinit(self.gpa);
        self.segments.deinit(self.gpa);
    }

    pub fn hasFloats(self: *const FloatContext) bool {
        return self.has_floats_;
    }
    pub fn hasActiveFloats(self: *const FloatContext, min_y: f32) bool {
        if (!self.has_floats_) return false;
        const last = self.segments.getLastOrNull() orelse return false;
        return last.y.end > min_y;
    }
    pub fn setWidth(self: *FloatContext, available_width: f32) void {
        self.available_width = available_width;
    }
    pub fn leftFloats(self: *const FloatContext) []const PlacedFloatedBox {
        return self.left_floats.items;
    }
    pub fn rightFloats(self: *const FloatContext) []const PlacedFloatedBox {
        return self.right_floats.items;
    }

    fn subdivideSegment(self: *FloatContext, idx: usize, divide_at_y: f32) Error!void {
        const old = &self.segments.items[idx];
        std.debug.assert(old.y.contains(divide_at_y) and old.y.start != divide_at_y);
        const new_segment: Segment = .{ .insets = old.insets, .has_float = old.has_float, .y = .{ .start = divide_at_y, .end = old.y.end } };
        old.y.end = divide_at_y;
        try self.segments.insert(self.gpa, idx + 1, new_segment);
    }

    pub fn placedPosition(self: *const FloatContext, placed: *const PlacedFloatedBox, direction: FloatDirection) Point(f32) {
        return switch (direction) {
            .left => .{ .x = placed.x_inset, .y = placed.y },
            .right => .{ .x = self.available_width - placed.x_inset - placed.width, .y = placed.y },
        };
    }

    fn updateLastPlacedFloat(self: *FloatContext, direction: FloatDirection, start: usize, end: usize) void {
        const slot = @backingInt(direction);
        self.last_placed_floats[slot].start = @max(self.last_placed_floats[slot].start, start);
        self.last_placed_floats[slot].end = @max(self.last_placed_floats[slot].end, end);
    }

    pub fn placeFloatedBox(self: *FloatContext, id: u64, floated_box: Size(f32), min_y: f32, cb_insets: FloatInsets, direction: FloatDirection, clear: Clear) Error!Point(f32) {
        self.has_floats_ = true;
        const placed = try self.placeFloatedBoxInner(id, floated_box, min_y, cb_insets, direction, clear);
        const slot = @backingInt(direction);
        const bottom = placed.y + placed.height;
        self.clear_bottoms[slot] = if (self.clear_bottoms[slot]) |b| fmax(b, bottom) else bottom;
        self.float_ceiling = if (self.float_ceiling) |ceil| fmax(ceil, placed.y) else placed.y;
        const pos = self.placedPosition(&placed, direction);
        switch (direction) {
            .left => try self.left_floats.append(self.gpa, placed),
            .right => try self.right_floats.append(self.gpa, placed),
        }
        return pos;
    }

    fn firstSegmentEndingAfter(self: *const FloatContext, from: usize, min_y: f32) usize {
        if (from > self.segments.items.len) return self.segments.items.len;
        var i = from;
        while (i < self.segments.items.len) : (i += 1) {
            if (self.segments.items[i].y.end > min_y) return i;
        }
        return self.segments.items.len;
    }

    fn placeFloatedBoxInner(self: *FloatContext, id: u64, floated_box: Size(f32), min_y_in: f32, cb_insets: FloatInsets, direction: FloatDirection, clear: Clear) Error!PlacedFloatedBox {
        const slot = @backingInt(direction);
        const min_y = fmax(fmax(min_y_in, self.float_ceiling orelse -inf), self.clearedThreshold(clear) orelse -inf);
        const float_start = @max(self.last_placed_floats[0].start, self.last_placed_floats[1].start);
        const hwm: usize = switch (clear) {
            .left => @max(float_start, self.last_placed_floats[0].end + 1),
            .right => @max(float_start, self.last_placed_floats[1].end + 1),
            .both => @max(self.last_placed_floats[0].end, self.last_placed_floats[1].end) + 1,
            .none => float_start,
        };
        var start_idx = self.firstSegmentEndingAfter(hwm, min_y);
        var start_y = min_y;
        var end_idx = start_idx;

        var start: ?usize = null;
        var end: ?usize = null;
        var placed_inset: f32 = undefined;
        outer: while (true) {
            if (start_idx >= self.segments.items.len) {
                start = null;
                end = null;
                placed_inset = cb_insets.get(direction);
                break :outer;
            }
            const start_segment = self.segments.items[start_idx];
            if (!start_segment.fitsFloatWidth(floated_box, direction, self.available_width, cb_insets)) {
                start_idx += 1;
                end_idx = @max(end_idx, start_idx);
                continue :outer;
            }
            start_y = fmax(start_y, start_segment.y.start);
            const available_height = start_segment.y.end - start_y;
            var fitter: FloatFitter = .{ .bfc_width = self.available_width, .slot_height = @as(f64, available_height), .cb_insets = cb_insets };
            fitter.unionInsets(start_segment.insets);
            while (true) {
                if (end_idx >= self.segments.items.len) {
                    start = start_idx;
                    end = null;
                    placed_inset = fitter.placedInset(direction);
                    break :outer;
                }
                const end_segment = self.segments.items[end_idx];
                fitter.unionInsets(end_segment.insets);
                if (!fitter.fitsHorizontally(floated_box.width, direction)) {
                    start_idx += 1;
                    end_idx = @max(end_idx, start_idx);
                    continue :outer;
                }
                if (end_idx != start_idx) fitter.addHeight(end_segment.y.end - end_segment.y.start);
                if (!fitter.fitsVertically(floated_box.height)) {
                    end_idx += 1;
                    continue;
                }
                start = start_idx;
                end = end_idx;
                placed_inset = fitter.placedInset(direction);
                break :outer;
            }
        }

        if (start == null) {
            const last_y_end = if (self.segments.getLastOrNull()) |s| s.y.end else -inf;
            if (start_y > last_y_end) {
                try self.segments.append(self.gpa, .{ .y = .{ .start = last_y_end, .end = start_y }, .insets = .zero, .has_float = .{ false, false } });
            }
            const sy = fmax(last_y_end, start_y);
            var insets = cb_insets;
            insets.ptr(direction).* += floated_box.width;
            var has_float = [2]bool{ false, false };
            has_float[slot] = true;
            try self.segments.append(self.gpa, .{ .y = .{ .start = sy, .end = sy + floated_box.height }, .insets = insets, .has_float = has_float });
            const si = self.segments.items.len - 1;
            self.updateLastPlacedFloat(direction, si, si + 1);
            return .{ .id = id, .width = floated_box.width, .height = floated_box.height, .y = sy, .x_inset = cb_insets.get(direction) };
        }

        var s_idx = start.?;
        if (start_y != self.segments.items[s_idx].y.start) {
            try self.subdivideSegment(s_idx, start_y);
            s_idx += 1;
            if (end) |*e| e.* += 1;
        }
        if (floated_box.height == 0) {
            const segment = self.segments.items[s_idx];
            try self.segments.insert(self.gpa, s_idx, .{ .y = .{ .start = start_y, .end = start_y }, .insets = segment.insets, .has_float = segment.has_float });
            end = s_idx;
        }
        const e_idx: usize = if (end) |e_in| blk: {
            var e = e_in;
            const end_y = start_y + floated_box.height;
            while (e > s_idx and end_y <= self.segments.items[e].y.start) e -= 1;
            if (self.segments.items[e].y.start < end_y and end_y < self.segments.items[e].y.end) {
                try self.subdivideSegment(e, end_y);
            }
            break :blk e;
        } else blk: {
            const last_y_end = self.segments.items[self.segments.items.len - 1].y.end;
            const end_y = start_y + floated_box.height;
            if (end_y > last_y_end) {
                try self.segments.append(self.gpa, .{ .y = .{ .start = last_y_end, .end = end_y }, .insets = cb_insets, .has_float = .{ false, false } });
            }
            break :blk self.segments.items.len - 1;
        };
        const placed_inset_plus_width = placed_inset + floated_box.width;
        for (self.segments.items[s_idx .. e_idx + 1]) |*seg| {
            seg.insets.ptr(direction).* = placed_inset_plus_width;
            seg.has_float[slot] = true;
        }
        self.updateLastPlacedFloat(direction, s_idx, e_idx + 1);
        return .{ .id = id, .width = floated_box.width, .height = floated_box.height, .y = start_y, .x_inset = placed_inset };
    }

    fn clearedSegment(self: *const FloatContext, clear: Clear) ?usize {
        const left_end = self.last_placed_floats[0].end;
        const right_end = self.last_placed_floats[1].end;
        return switch (clear) {
            .left => if (left_end > 0) left_end else null,
            .right => if (right_end > 0) right_end else null,
            .both => if (left_end > 0 or right_end > 0) @max(left_end, right_end) else null,
            .none => null,
        };
    }

    pub fn clearedThreshold(self: *const FloatContext, clear: Clear) ?f32 {
        return switch (clear) {
            .left => self.clear_bottoms[0],
            .right => self.clear_bottoms[1],
            .both => if (self.clear_bottoms[0] != null and self.clear_bottoms[1] != null)
                fmax(self.clear_bottoms[0].?, self.clear_bottoms[1].?)
            else
                self.clear_bottoms[0] orelse self.clear_bottoms[1],
            .none => null,
        };
    }

    pub fn findContentSlot(self: *const FloatContext, min_y_in: f32, height: f32, cb_insets: FloatInsets, clear: Clear, after: ?usize) ContentSlot {
        if (!self.hasActiveFloats(min_y_in)) {
            return .{ .x = cb_insets.left, .y = min_y_in, .width = self.available_width - cb_insets.left - cb_insets.right, .height = inf };
        }
        const min_y = fmax(min_y_in, self.clearedThreshold(clear) orelse -inf);
        const at_least: usize = if (after) |a| a + 1 else 0;
        const hwm = @max(at_least, if (self.clearedSegment(clear)) |s| s + 1 else 0);
        const start_idx = self.firstSegmentEndingAfter(hwm, min_y);
        if (start_idx < self.segments.items.len) {
            const segment = self.segments.items[start_idx];
            const y = fmax(segment.y.start, min_y);
            const end_y = y + height;
            var insets = cb_insets.max(segment.insets);
            var slot_height = inf;
            for (self.segments.items[start_idx + 1 ..]) |seg| {
                if (seg.y.start < end_y) {
                    insets = insets.max(seg.insets);
                } else if (seg.insets.left > insets.left or seg.insets.right > insets.right) {
                    slot_height = seg.y.start - y;
                    break;
                }
            }
            return .{ .segment_id = start_idx, .x = insets.left, .y = y, .width = self.available_width - insets.left - insets.right, .height = slot_height };
        }
        return .{ .x = cb_insets.left, .y = min_y, .width = self.available_width - cb_insets.left - cb_insets.right, .height = inf };
    }

    pub fn findBfcSlot(self: *const FloatContext, min_y_in: f32, min_height: f32, cb_insets: FloatInsets, margins: FloatInsets, direction: style_mod.Direction, clear: Clear, after: ?usize) BfcSlot {
        const margin_insets = cb_insets.add(margins);
        const no_float_width = self.available_width - margin_insets.left - margin_insets.right;
        const no_float_slot: BfcSlot = .{ .x = margin_insets.left, .y = min_y_in, .border_width = no_float_width, .stretch_width = no_float_width, .height = inf };
        if (!self.hasActiveFloats(min_y_in)) return no_float_slot;
        const min_y = fmax(min_y_in, self.clearedThreshold(clear) orelse -inf);
        const at_least: usize = if (after) |a| a + 1 else 0;
        const hwm = @max(at_least, if (self.clearedSegment(clear)) |s| s + 1 else 0);
        const start_idx = self.firstSegmentEndingAfter(hwm, min_y);
        if (start_idx < self.segments.items.len) {
            const segment = self.segments.items[start_idx];
            const y = fmax(segment.y.start, min_y);
            var combined = segment;
            var i = start_idx + 1;
            while (i < self.segments.items.len and self.segments.items[i].y.start < y + min_height) : (i += 1) {
                combined.unionWith(&self.segments.items[i]);
            }
            var slot_height = inf;
            while (i < self.segments.items.len) : (i += 1) {
                if (self.segments.items[i].isNarrowerThan(&combined)) {
                    slot_height = self.segments.items[i].y.start - y;
                    break;
                }
            }
            const insets = combined.insets;
            const has_float = combined.has_float;
            const lead: FloatDirection = if (direction == .ltr) .left else .right;
            const trail = lead.opposite();
            const has_lead_float = has_float[@backingInt(lead)];
            const has_trail_float = has_float[@backingInt(trail)];
            var fit_insets: FloatInsets = .zero;
            var stretch_insets: FloatInsets = .zero;
            fit_insets.ptr(lead).* = if (has_lead_float) fmax(insets.get(lead), margin_insets.get(lead)) else margin_insets.get(lead);
            stretch_insets.ptr(lead).* = fit_insets.get(lead);
            fit_insets.ptr(trail).* = if (has_trail_float) fmax(insets.get(trail), cb_insets.get(trail)) else fmin(margin_insets.get(trail), cb_insets.get(trail));
            stretch_insets.ptr(trail).* = if (has_trail_float) fmax(insets.get(trail), margin_insets.get(trail)) else margin_insets.get(trail);
            return .{
                .segment_id = start_idx,
                .x = fit_insets.left,
                .y = y,
                .border_width = self.available_width - fit_insets.left - fit_insets.right,
                .stretch_width = self.available_width - stretch_insets.left - stretch_insets.right,
                .height = slot_height,
            };
        }
        var slot = no_float_slot;
        slot.y = fmax(if (self.segments.getLastOrNull()) |s| s.y.end else min_y, min_y);
        return slot;
    }
};

/// The intrinsic width contribution of floats in a block container.
pub const FloatIntrinsicWidthCalculator = struct {
    available_width: style_mod.AvailableSpace,
    side_sums: [2]f32 = .{ 0, 0 },
    contribution: f32 = 0,
    widest: f32 = 0,

    pub fn init(available_width: style_mod.AvailableSpace) FloatIntrinsicWidthCalculator {
        return .{ .available_width = available_width };
    }
    pub fn addFloat(self: *FloatIntrinsicWidthCalculator, width: f32, direction: FloatDirection, clear: Clear) void {
        switch (self.available_width) {
            .definite, .max_content => {
                if (clear == .left or clear == .both) self.side_sums[0] = 0;
                if (clear == .right or clear == .both) self.side_sums[1] = 0;
                self.side_sums[@backingInt(direction)] += width;
                self.contribution = fmax(self.contribution, self.side_sums[0] + self.side_sums[1]);
            },
            .min_content => self.contribution = fmax(self.contribution, width),
        }
        self.widest = fmax(self.widest, width);
    }
    pub fn result(self: *const FloatIntrinsicWidthCalculator) f32 {
        return switch (self.available_width) {
            .definite => |aw| fmax(fmin(self.contribution, aw), self.widest),
            else => self.contribution,
        };
    }
};
