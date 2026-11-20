//! Helpers shared by the layout algorithms (port of taffy/src/compute/common/* and the private
//! `LayoutPartialTreeExt` trait).

const std = @import("std");
const geo = @import("../geometry.zig");
const style = @import("../style.zig");
const tree_mod = @import("../tree.zig");
const Size = geo.Size;
const Rect = geo.Rect;
const Point = geo.Point;
const Line = geo.Line;
const fmax = geo.fmax;
const fmin = geo.fmin;
const AvailableSpace = style.AvailableSpace;
const NodeId = tree_mod.NodeId;
const Error = tree_mod.Error;
const LayoutInput = tree_mod.LayoutInput;
const LayoutOutput = tree_mod.LayoutOutput;
const SizingMode = tree_mod.SizingMode;

// ---------------------------------------------------------------- tree helpers

/// The `calc()` resolver of a tree: its `resolveCalcValue` if it declares one, else `Calc.none`.
pub fn calcOf(tree: anytype) style.Calc {
    const T = @typeInfo(@TypeOf(tree)).pointer.child;
    if (comptime @hasDecl(T, "resolveCalcValue")) {
        const W = struct {
            fn f(ctx: ?*const anyopaque, handle: style.CalcHandle, basis: f32) f32 {
                const t: *const T = @ptrCast(@alignCast(ctx.?));
                return t.resolveCalcValue(handle, basis);
            }
        };
        return .{ .ctx = tree, .func = W.f };
    }
    return .none;
}

pub fn measureChildSize(
    tree: anytype,
    node: NodeId,
    known_dimensions: Size(?f32),
    parent_size: Size(?f32),
    available_space: Size(AvailableSpace),
    sizing_mode: SizingMode,
    axis: geo.AbsoluteAxis,
    vertical_margins_are_collapsible: Line(bool),
) Error!f32 {
    var out = try tree.computeChildLayout(node, .{
        .known_dimensions = known_dimensions,
        .parent_size = parent_size,
        .available_space = available_space,
        .sizing_mode = sizing_mode,
        .axis = .fromAbs(axis),
        .run_mode = .compute_size,
        .vertical_margins_are_collapsible = vertical_margins_are_collapsible,
    });
    out.deinit(tree.allocator());
    return out.size.getAbs(axis);
}

pub fn measureChildSizeBoth(
    tree: anytype,
    node: NodeId,
    known_dimensions: Size(?f32),
    parent_size: Size(?f32),
    available_space: Size(AvailableSpace),
    sizing_mode: SizingMode,
    vertical_margins_are_collapsible: Line(bool),
) Error!Size(f32) {
    var out = try tree.computeChildLayout(node, .{
        .known_dimensions = known_dimensions,
        .parent_size = parent_size,
        .available_space = available_space,
        .sizing_mode = sizing_mode,
        .axis = .both,
        .run_mode = .compute_size,
        .vertical_margins_are_collapsible = vertical_margins_are_collapsible,
    });
    out.deinit(tree.allocator());
    return out.size;
}

pub fn performChildLayout(
    tree: anytype,
    node: NodeId,
    known_dimensions: Size(?f32),
    parent_size: Size(?f32),
    available_space: Size(AvailableSpace),
    sizing_mode: SizingMode,
    vertical_margins_are_collapsible: Line(bool),
) Error!LayoutOutput {
    return tree.computeChildLayout(node, .{
        .known_dimensions = known_dimensions,
        .parent_size = parent_size,
        .available_space = available_space,
        .sizing_mode = sizing_mode,
        .axis = .both,
        .run_mode = .perform_layout,
        .vertical_margins_are_collapsible = vertical_margins_are_collapsible,
    });
}

// ---------------------------------------------------------------- alignment

pub fn childFirstBaseline(first_baseline: ?f32, height: f32, overflow_y: style.Overflow) ?f32 {
    if (overflow_y.isScrollContainer()) return fmax(fmin(first_baseline orelse height, height), 0);
    return first_baseline;
}

pub fn resolveSelfAlignmentSafety(alignment: style.AlignItems, overflows: bool) style.AlignItemsKeyword {
    return if (alignment.safety == .safe and overflows) .start else alignment.keyword;
}

pub fn applyAlignmentFallback(free_space: f32, num_items: usize, alignment_mode: style.AlignContent) style.AlignContentKeyword {
    var keyword: style.AlignContentKeyword = if (alignment_mode.keyword == .normal) .stretch else alignment_mode.keyword;
    var is_safe = alignment_mode.safety == .safe;
    if (num_items <= 1 or free_space <= 0) {
        switch (keyword) {
            .stretch => keyword = .flex_start,
            .space_between => {
                keyword = .flex_start;
                is_safe = true;
            },
            .space_around, .space_evenly => {
                keyword = .center;
                is_safe = true;
            },
            else => {},
        }
    }
    if (free_space <= 0 and is_safe) keyword = .start;
    return keyword;
}

pub fn computeAlignmentOffset(
    free_space: f32,
    num_items: usize,
    gap: f32,
    alignment_mode: style.AlignContentKeyword,
    layout_is_flex_reversed: bool,
    is_first: bool,
) f32 {
    const n: f32 = @floatFromInt(num_items);
    if (is_first) {
        return switch (alignment_mode) {
            .start => 0,
            .flex_start => if (layout_is_flex_reversed) free_space else 0,
            .end => free_space,
            .flex_end => if (layout_is_flex_reversed) 0 else free_space,
            .center => free_space / 2,
            .normal, .stretch => 0,
            .space_between => 0,
            .space_around => if (free_space >= 0) (free_space / n) / 2 else free_space / 2,
            .space_evenly => if (free_space >= 0) free_space / (n + 1) else free_space / 2,
        };
    }
    const fs = fmax(free_space, 0);
    return gap + switch (alignment_mode) {
        .start, .flex_start, .end, .flex_end, .center, .normal, .stretch => @as(f32, 0),
        .space_between => fs / (n - 1),
        .space_around => fs / n,
        .space_evenly => fs / (n + 1),
    };
}

// ---------------------------------------------------------------- scrollable overflow

pub const ScrollableOverflowContainer = struct {
    parent_is_scroll_container: bool,
    parent_size: Size(f32),
    reversed: Point(bool),
    padding: Rect(f32),
};

pub fn computeScrollableOverflowContribution(
    location: Point(f32),
    size: Size(f32),
    scrollable_overflow_rect_in: Rect(f32),
    border: Rect(f32),
    overflow: Point(style.Overflow),
    contain: style.Contain,
    container: *const ScrollableOverflowContainer,
    margin: Rect(f32),
) Rect(f32) {
    const so: Rect(f32) = .{
        .left = scrollable_overflow_rect_in.left + border.left,
        .right = scrollable_overflow_rect_in.right + border.left,
        .top = scrollable_overflow_rect_in.top + border.top,
        .bottom = scrollable_overflow_rect_in.bottom + border.top,
    };
    const is_scroll_container = overflow.x.isScrollContainer() or overflow.y.isScrollContainer();
    const contained = contain.containsScrollableOverflow();
    const propagates_x = !is_scroll_container and !contained and overflow.x == .visible;
    const propagates_y = !is_scroll_container and !contained and overflow.y == .visible;
    const end_w = if (propagates_x) fmax(size.width, so.right) else size.width;
    const end_h = if (propagates_y) fmax(size.height, so.bottom) else size.height;
    if (end_w <= 0 or end_h <= 0) return geo.rect_zero;
    const start_x = if (propagates_x) fmin(0, so.left) else 0;
    const start_y = if (propagates_y) fmin(0, so.top) else 0;
    const contribution: Rect(f32) = .{
        .left = location.x + start_x,
        .right = location.x + end_w,
        .top = location.y + start_y,
        .bottom = location.y + end_h,
    };
    const c = container.*;
    const unreachable_x = if (c.reversed.x) contribution.left >= c.parent_size.width else contribution.right <= 0;
    const unreachable_y = if (c.reversed.y) contribution.top >= c.parent_size.height else contribution.bottom <= 0;
    if (c.parent_is_scroll_container and (unreachable_x or unreachable_y)) return geo.rect_zero;
    if (!c.parent_is_scroll_container) return contribution;
    var padded = contribution;
    if (c.reversed.x) {
        padded.left = fmin(padded.left, location.x - fmax(0, c.padding.left + margin.left));
    } else {
        padded.right = fmax(padded.right, location.x + size.width + fmax(0, c.padding.right + margin.right));
    }
    if (c.reversed.y) {
        padded.top = fmin(padded.top, location.y - fmax(0, c.padding.top + margin.top));
    } else {
        padded.bottom = fmax(padded.bottom, location.y + size.height + fmax(0, c.padding.bottom + margin.bottom));
    }
    return padded;
}

pub fn finalizeScrollableOverflow(rect_in: Rect(f32), size_in: Size(f32), reversed_in: Point(bool), is_scroll_container: bool) tree_mod.ScrollableOverflow {
    var rect = rect_in;
    const size: Size(f32) = .{ .width = fmax(size_in.width, 0), .height = fmax(size_in.height, 0) };
    var reversed: Point(bool) = .{ .x = false, .y = false };
    if (is_scroll_container) {
        if (reversed_in.x) rect.right = fmin(rect.right, size.width) else rect.left = 0;
        if (reversed_in.y) rect.bottom = fmin(rect.bottom, size.height) else rect.top = 0;
        reversed = reversed_in;
    }
    return .init(rect, reversed);
}

// ---------------------------------------------------------------- sizing keywords

pub const SizingKeywordResolution = union(enum) {
    measure: AvailableSpace,
    exact: f32,
};

pub fn resolveSizingKeyword(s: style.Length, stretch_size: ?f32, percent_resolution_basis: ?f32, c: style.Calc) ?SizingKeywordResolution {
    return switch (s.tag) {
        .min_content => .{ .measure = .min_content },
        .max_content => .{ .measure = .max_content },
        .fit_content_px => .{ .measure = .{ .definite = s.value } },
        .fit_content_percent => if (percent_resolution_basis) |b| .{ .measure = .{ .definite = b * s.value } } else null,
        .fit_content_keyword => if (stretch_size) |sz| .{ .measure = .{ .definite = sz } } else null,
        .fit_content_calc => if (percent_resolution_basis) |b| .{ .measure = .{ .definite = c.resolve(s.calc_handle, b) } } else null,
        .stretch => if (stretch_size) |sz| .{ .exact = sz } else null,
        else => null,
    };
}

pub fn resolveAbsoluteSizingKeywords(
    tree: anytype,
    node: NodeId,
    known_dimensions: *Size(?f32),
    size_style: Size(style.Length),
    area_size: Size(f32),
    inset: Rect(?f32),
    margin: Rect(?f32),
    sizing_mode: SizingMode,
) Error!void {
    const c = calcOf(tree);
    const stretch_size: Size(f32) = .{
        .width = fmax(area_size.width - (inset.left orelse 0) - (inset.right orelse 0) - (margin.left orelse 0) - (margin.right orelse 0), 0),
        .height = fmax(area_size.height - (inset.top orelse 0) - (inset.bottom orelse 0) - (margin.top orelse 0) - (margin.bottom orelse 0), 0),
    };
    const area_opt = area_size.toOptional();
    const keyword_width = if (known_dimensions.width == null) resolveSizingKeyword(size_style.width, stretch_size.width, area_size.width, c) else null;
    const keyword_height = if (known_dimensions.height == null) resolveSizingKeyword(size_style.height, stretch_size.height, area_size.height, c) else null;
    if (keyword_width != null and keyword_height != null and keyword_width.? == .measure and keyword_height.? == .measure) {
        const measured = try measureChildSizeBoth(tree, node, geo.size_none, area_opt, .{ .width = keyword_width.?.measure, .height = keyword_height.?.measure }, sizing_mode, geo.line_false);
        known_dimensions.* = measured.toOptional();
        return;
    }
    if (keyword_width) |r| {
        known_dimensions.width = switch (r) {
            .exact => |w| w,
            .measure => |aw| try measureChildSize(tree, node, known_dimensions.*, area_opt, .{ .width = aw, .height = .{ .definite = stretch_size.height } }, sizing_mode, .horizontal, geo.line_false),
        };
    }
    if (keyword_height) |r| {
        known_dimensions.height = switch (r) {
            .exact => |h| h,
            .measure => |ah| try measureChildSize(tree, node, known_dimensions.*, area_opt, .{
                .width = .{ .definite = known_dimensions.width orelse stretch_size.width },
                .height = ah,
            }, sizing_mode, .vertical, geo.line_false),
        };
    }
}
