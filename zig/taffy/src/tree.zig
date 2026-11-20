//! Layout inputs and outputs (port of taffy/src/tree/layout.rs and node.rs).

const std = @import("std");
const Allocator = std.mem.Allocator;
const geo = @import("geometry.zig");
const style = @import("style.zig");
const Size = geo.Size;
const Rect = geo.Rect;
const Point = geo.Point;
const Line = geo.Line;
const AvailableSpace = style.AvailableSpace;

/// A node handle. The owned `TaffyTree` uses indices; a host tree may encode its own handles.
pub const NodeId = u64;

pub const Error = Allocator.Error;

/// The scrollable overflow rectangle of a box, relative to its padding box origin. `reversed`
/// records which axes scroll from the end (RTL inline axis, reversed flex axes).
pub const ScrollableOverflow = struct {
    rect_: Rect(f32) = geo.rect_zero,
    reversed: Point(bool) = .{ .x = false, .y = false },

    pub const zero: ScrollableOverflow = .{};

    pub fn init(r: Rect(f32), reversed: Point(bool)) ScrollableOverflow {
        std.debug.assert(r.left <= 0 and r.top <= 0 and r.right >= 0 and r.bottom >= 0);
        return .{ .rect_ = r, .reversed = reversed };
    }
    pub fn rect(self: ScrollableOverflow) Rect(f32) {
        return self.rect_;
    }
    pub fn isReversed(self: ScrollableOverflow) Point(bool) {
        return self.reversed;
    }
    pub fn transpose(self: ScrollableOverflow) ScrollableOverflow {
        return .{ .rect_ = self.rect_.transpose(), .reversed = self.reversed.transpose() };
    }
};

pub const RunMode = enum { perform_layout, compute_size, perform_hidden_layout };
pub const SizingMode = enum { content_size, inherent_size };

pub const CollapsibleMarginSet = struct {
    positive: f32 = 0,
    negative: f32 = 0,

    pub const zero: CollapsibleMarginSet = .{};

    pub fn fromMargin(margin: f32) CollapsibleMarginSet {
        return if (margin >= 0) .{ .positive = margin } else .{ .negative = margin };
    }
    pub fn collapseWithMargin(self: CollapsibleMarginSet, margin: f32) CollapsibleMarginSet {
        var s = self;
        if (margin >= 0) s.positive = geo.fmax(s.positive, margin) else s.negative = geo.fmin(s.negative, margin);
        return s;
    }
    pub fn collapseWithSet(self: CollapsibleMarginSet, other: CollapsibleMarginSet) CollapsibleMarginSet {
        return .{ .positive = geo.fmax(self.positive, other.positive), .negative = geo.fmin(self.negative, other.negative) };
    }
    pub fn resolve(self: CollapsibleMarginSet) f32 {
        return self.positive + self.negative;
    }
    pub fn eql(a: CollapsibleMarginSet, b: CollapsibleMarginSet) bool {
        return a.positive == b.positive and a.negative == b.negative;
    }
};

pub const RequestedAxis = enum {
    horizontal,
    vertical,
    both,

    pub fn fromAbs(axis: geo.AbsoluteAxis) RequestedAxis {
        return if (axis == .horizontal) .horizontal else .vertical;
    }
    pub fn transpose(self: RequestedAxis) RequestedAxis {
        return switch (self) {
            .horizontal => .vertical,
            .vertical => .horizontal,
            .both => .both,
        };
    }
};

/// The input to a node's layout computation.
pub const LayoutInput = struct {
    run_mode: RunMode,
    sizing_mode: SizingMode,
    axis: RequestedAxis,
    known_dimensions: Size(?f32),
    known_dimensions_are_definite: Size(bool) = .{ .width = true, .height = true },
    parent_size: Size(?f32),
    available_space: Size(AvailableSpace),
    vertical_margins_are_collapsible: Line(bool) = geo.line_false,

    pub const hidden: LayoutInput = .{
        .run_mode = .perform_hidden_layout,
        .sizing_mode = .inherent_size,
        .axis = .both,
        .known_dimensions = geo.size_none,
        .parent_size = geo.size_none,
        .available_space = style.available_max_content,
    };
};

pub const Baselines = struct {
    first: ?f32 = null,
    last: ?f32 = null,

    pub const none: Baselines = .{};
    pub fn fromFirst(first: ?f32) Baselines {
        return .{ .first = first };
    }
};

pub const AxisStaticEdge = enum { start, center, end };

pub const AxisStaticAlign = struct {
    keyword: AxisStaticEdge,
    safety: style.AlignmentSafety,
    fallback: AxisStaticEdge,

    pub fn fromKeyword(keyword: AxisStaticEdge) AxisStaticAlign {
        return .{ .keyword = keyword, .safety = .default, .fallback = keyword };
    }
};

/// The static-position rectangle of an out-of-flow box in one axis and its alignment in it.
pub const AxisStaticPosition = struct {
    area: Line(f32),
    @"align": AxisStaticAlign,

    pub fn fromEdge(anchor: f32, edge: AxisStaticEdge) AxisStaticPosition {
        return .{ .area = .{ .start = anchor, .end = anchor }, .@"align" = .fromKeyword(edge) };
    }

    pub fn fromAlignment(alignment: style.AlignSelf, area: Line(f32), axis_is_rtl: bool) AxisStaticPosition {
        std.debug.assert(alignment.keyword != .self_start and alignment.keyword != .self_end);
        const fallback: style.AlignItemsKeyword = if (alignment.safety == .safe) .start else alignment.keyword;
        return .{
            .area = area,
            .@"align" = .{
                .keyword = edgeFor(alignment.keyword, axis_is_rtl),
                .safety = alignment.safety,
                .fallback = edgeFor(fallback, axis_is_rtl),
            },
        };
    }

    fn edgeFor(keyword: style.AlignItemsKeyword, axis_is_rtl: bool) AxisStaticEdge {
        const start_position = (keyword != .end and keyword != .flex_end) != axis_is_rtl;
        if (keyword == .center) return .center;
        return if (start_position) .start else .end;
    }
};

/// An out-of-flow (absolutely or fixed positioned) box waiting for its containing block.
pub const OofCandidate = struct {
    node: NodeId,
    order: u32,
    position: style.Position,
    static_position: Point(AxisStaticPosition),
};

/// A list of out-of-flow candidates. Owned by whoever holds the `LayoutOutput` it is in; it is
/// allocated with the layout tree's allocator. Most outputs carry none (no allocation).
pub const OofCandidates = struct {
    list: std.ArrayList(OofCandidate) = .empty,

    pub const none: OofCandidates = .{};

    pub fn deinit(self: *OofCandidates, gpa: Allocator) void {
        self.list.deinit(gpa);
        self.* = .{};
    }
    pub fn isEmpty(self: *const OofCandidates) bool {
        return self.list.items.len == 0;
    }
    pub fn slice(self: *const OofCandidates) []const OofCandidate {
        return self.list.items;
    }
    pub fn push(self: *OofCandidates, gpa: Allocator, c: OofCandidate) Error!void {
        try self.list.append(gpa, c);
    }
    /// Move all of `other`'s candidates to the end of this list (leaves `other` empty).
    pub fn append(self: *OofCandidates, gpa: Allocator, other: *OofCandidates) Error!void {
        if (other.isEmpty()) return;
        if (self.list.capacity == 0) {
            self.* = other.take();
            return;
        }
        try self.list.appendSlice(gpa, other.list.items);
        other.deinit(gpa);
    }
    /// Take ownership of the list (leaves this one empty).
    pub fn take(self: *OofCandidates) OofCandidates {
        const out = self.*;
        self.* = .{};
        return out;
    }
    pub fn clone(self: *const OofCandidates, gpa: Allocator) Error!OofCandidates {
        if (self.isEmpty()) return .{};
        return .{ .list = try self.list.clone(gpa) };
    }
    pub fn translate(self: *OofCandidates, offset: Point(f32)) void {
        for (self.list.items) |*c| {
            c.static_position.x.area.start += offset.x;
            c.static_position.x.area.end += offset.x;
            c.static_position.y.area.start += offset.y;
            c.static_position.y.area.end += offset.y;
        }
    }
};

/// The area against which a container's out-of-flow children are positioned (its padding box,
/// minus scrollbar gutters), relative to its border box.
pub const OofPositioningArea = struct {
    size: Size(f32),
    offset: Point(f32),
};

/// The output of a node's layout computation. Owns `oof_candidates` (see `deinit`).
pub const LayoutOutput = struct {
    size: Size(f32),
    scrollable_overflow_rect: ScrollableOverflow = .zero,
    baselines: Baselines = .none,
    top_margin: CollapsibleMarginSet = .zero,
    bottom_margin: CollapsibleMarginSet = .zero,
    margins_can_collapse_through: bool = false,
    oof_candidates: OofCandidates = .none,
    oof_positioning_area: ?OofPositioningArea = null,

    pub const hidden: LayoutOutput = .{ .size = geo.size_zero };

    pub fn fromSizesAndBaselines(size: Size(f32), overflow: ScrollableOverflow, baselines: Baselines) LayoutOutput {
        return .{ .size = size, .scrollable_overflow_rect = overflow, .baselines = baselines };
    }
    pub fn fromSizes(size: Size(f32), overflow: ScrollableOverflow) LayoutOutput {
        return .{ .size = size, .scrollable_overflow_rect = overflow };
    }
    pub fn fromOuterSize(size: Size(f32)) LayoutOutput {
        return .{ .size = size };
    }
    pub fn deinit(self: *LayoutOutput, gpa: Allocator) void {
        self.oof_candidates.deinit(gpa);
    }
    pub fn clone(self: *const LayoutOutput, gpa: Allocator) Error!LayoutOutput {
        var out = self.*;
        out.oof_candidates = try self.oof_candidates.clone(gpa);
        return out;
    }
};

/// The final (or unrounded) layout of a node, relative to its parent (or, for an out-of-flow box,
/// to its containing block).
pub const Layout = struct {
    /// The order of the node among its siblings (paint order).
    order: u32 = 0,
    location: Point(f32) = geo.point_zero,
    size: Size(f32) = geo.size_zero,
    scrollable_overflow_rect: ScrollableOverflow = .zero,
    scrollbar_size: Size(f32) = geo.size_zero,
    border: Rect(f32) = geo.rect_zero,
    padding: Rect(f32) = geo.rect_zero,
    margin: Rect(f32) = geo.rect_zero,

    pub fn withOrder(order: u32) Layout {
        return .{ .order = order };
    }
    pub fn contentBoxWidth(self: Layout) f32 {
        return self.size.width - self.padding.left - self.padding.right - self.border.left - self.border.right;
    }
    pub fn contentBoxHeight(self: Layout) f32 {
        return self.size.height - self.padding.top - self.padding.bottom - self.border.top - self.border.bottom;
    }
    pub fn contentBoxSize(self: Layout) Size(f32) {
        return .{ .width = self.contentBoxWidth(), .height = self.contentBoxHeight() };
    }
    pub fn contentBoxX(self: Layout) f32 {
        return self.location.x + self.border.left + self.padding.left;
    }
    pub fn contentBoxY(self: Layout) f32 {
        return self.location.y + self.border.top + self.padding.top;
    }
    /// The width of the scrollable overflow (the scroll range), as `Element.scrollWidth` minus
    /// the client width.
    pub fn scrollWidth(self: Layout) f32 {
        const o = self.scrollable_overflow_rect;
        if (o.reversed.x) return -o.rect_.left;
        return geo.fmax(0, o.rect_.right + geo.fmin(self.scrollbar_size.width, self.size.width) - self.size.width + self.border.left + self.border.right);
    }
    pub fn scrollHeight(self: Layout) f32 {
        const o = self.scrollable_overflow_rect;
        if (o.reversed.y) return -o.rect_.top;
        return geo.fmax(0, o.rect_.bottom + geo.fmin(self.scrollbar_size.height, self.size.height) - self.size.height + self.border.top + self.border.bottom);
    }
};
