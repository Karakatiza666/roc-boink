//! Leaf layout: a node without children sized by a measure function
//! (port of taffy/src/compute/leaf.rs).

const std = @import("std");
const geo = @import("../geometry.zig");
const style_mod = @import("../style.zig");
const tree_mod = @import("../tree.zig");
const common = @import("common.zig");
const mm = @import("../math.zig");
const Size = geo.Size;
const Rect = geo.Rect;
const fmax = geo.fmax;
const AvailableSpace = style_mod.AvailableSpace;
const Style = style_mod.Style;
const LayoutInput = tree_mod.LayoutInput;
const LayoutOutput = tree_mod.LayoutOutput;

/// Lay out a leaf. `measure.measure(known_dimensions, available_space) Size(f32)` returns the
/// content size; `measure` may be any value with such a method (or `NoMeasure`).
pub fn computeLeafLayout(inputs: LayoutInput, s: *const Style, c: style_mod.Calc, measure: anytype) LayoutOutput {
    const known_dimensions = inputs.known_dimensions;
    const parent_size = inputs.parent_size;
    const sizing_mode = inputs.sizing_mode;
    const run_mode = inputs.run_mode;

    const padding = style_mod.resolveRectOrZero(s.padding, parent_size.width, c);
    const border = style_mod.resolveRectOrZero(s.border, parent_size.width, c);
    const padding_border = padding.add(border);
    const pb_sum = padding_border.sumAxes();
    const box_sizing_adjustment = if (s.box_sizing == .content_box) pb_sum else geo.size_zero;

    var node_size: Size(?f32) = undefined;
    var node_min_size: Size(?f32) = undefined;
    var node_max_size: Size(?f32) = undefined;
    var aspect_ratio: ?f32 = undefined;
    switch (sizing_mode) {
        .content_size => {
            node_size = known_dimensions;
            node_min_size = geo.size_none;
            node_max_size = geo.size_none;
            aspect_ratio = null;
        },
        .inherent_size => {
            aspect_ratio = s.aspect_ratio;
            const style_size = mm.maybeAdd(style_mod.resolveSize(s.size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), box_sizing_adjustment);
            node_min_size = mm.maybeAdd(style_mod.resolveSize(s.min_size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), box_sizing_adjustment);
            node_max_size = mm.maybeAdd(style_mod.resolveSize(s.max_size, parent_size, c), box_sizing_adjustment);
            node_size = known_dimensions.orElse(style_size);
        },
    }

    // Scrollbar gutters are reserved in the opposite axis of the scrolling axis.
    const gutter_x: f32 = if (s.overflow.y == .scroll) s.scrollbar_width else 0;
    const gutter_y: f32 = if (s.overflow.x == .scroll) s.scrollbar_width else 0;
    var content_box_inset = padding_border;
    content_box_inset.right += gutter_x;
    content_box_inset.bottom += gutter_y;

    const has_styles_preventing_being_collapsed_through = !s.isBlock() or
        s.overflow.x.isScrollContainer() or
        s.overflow.y.isScrollContainer() or
        s.position.isOutOfFlow() or
        s.contain.establishesIndependentFormattingContext() or
        padding.top > 0 or padding.bottom > 0 or border.top > 0 or border.bottom > 0 or
        (node_size.height != null and node_size.height.? > 0) or
        (node_min_size.height != null and node_min_size.height.? > 0);

    if (run_mode == .compute_size and has_styles_preventing_being_collapsed_through) {
        if (node_size.width) |w| if (node_size.height) |h| {
            const size = mm.maybeMax(mm.maybeClamp(Size(f32).init(w, h), node_min_size, node_max_size), pb_sum.toOptional());
            return .{ .size = size };
        };
    }

    const avail_w = (if (known_dimensions.width) |w| AvailableSpace{ .definite = w } else inputs.available_space.width)
        .maybeSet(known_dimensions.width).maybeSet(node_size.width);
    const avail_h = (if (known_dimensions.height) |h| AvailableSpace{ .definite = h } else inputs.available_space.height)
        .maybeSet(known_dimensions.height).maybeSet(node_size.height);
    const available_space: Size(AvailableSpace) = .{
        .width = switch (avail_w) {
            .definite => |v| .{ .definite = mm.maybeClamp(v, node_min_size.width, node_max_size.width) - content_box_inset.horizontalAxisSum() },
            else => avail_w,
        },
        .height = switch (avail_h) {
            .definite => |v| .{ .definite = mm.maybeClamp(v, node_min_size.height, node_max_size.height) - content_box_inset.verticalAxisSum() },
            else => avail_h,
        },
    };

    const measured_size: Size(f32) = measure.measure(switch (run_mode) {
        .compute_size => known_dimensions,
        .perform_layout => geo.size_none,
        .perform_hidden_layout => unreachable,
    }, available_space);

    const clamped_size = mm.maybeClamp(known_dimensions.orElse(node_size).unwrapOr(measured_size.add(content_box_inset.sumAxes())), node_min_size, node_max_size);
    var size: Size(f32) = .{
        .width = clamped_size.width,
        .height = fmax(clamped_size.height, if (aspect_ratio) |r| clamped_size.width / r else 0),
    };
    size = mm.maybeMax(size, pb_sum.toOptional());

    // Scrollable overflow
    const is_scroll_container = s.overflow.x.isScrollContainer() or s.overflow.y.isScrollContainer();
    const is_rtl = s.direction.isRtl();
    const start_padding = if (is_rtl) padding.right else padding.left;
    const end_padding = if (is_rtl) padding.left else padding.right;
    const client_width = fmax(size.width - border.horizontalAxisSum() - gutter_x, 0);
    const content_end = start_padding + measured_size.width + (if (is_scroll_container) end_padding else 0);
    const rect: Rect(f32) = .{
        .left = if (is_rtl) geo.fmin(client_width - content_end, 0) else 0,
        .right = if (is_rtl) client_width else content_end,
        .top = 0,
        .bottom = padding.top + measured_size.height + (if (is_scroll_container) padding.bottom else 0),
    };
    const overflow = common.finalizeScrollableOverflow(
        rect,
        size.sub(border.sumAxes()).sub(.{ .width = gutter_x, .height = gutter_y }),
        .{ .x = is_rtl, .y = false },
        is_scroll_container,
    );

    return .{
        .size = size,
        .scrollable_overflow_rect = overflow,
        .margins_can_collapse_through = !has_styles_preventing_being_collapsed_through and size.height == 0 and measured_size.height == 0,
    };
}

/// A measure function for nodes without content (Taffy's `compute_layout` default): zero.
pub const NoMeasure = struct {
    pub fn measure(_: NoMeasure, _: Size(?f32), _: Size(AvailableSpace)) Size(f32) {
        return geo.size_zero;
    }
};
