//! The style model (port of taffy/src/style/*: CompactLength, Dimension, AvailableSpace,
//! alignment, flex, block and float styles, and the `Style` struct).
//!
//! Taffy's three length types (`LengthPercentage`, `LengthPercentageAuto`, `Dimension`) share one
//! tagged representation (`CompactLength`). In Zig they are one type, `Length`, with three aliases
//! kept for documentation: a `LengthPercentage` should only hold `px`, `percent` or `calc`, and a
//! `LengthPercentageAuto` additionally `auto`.

const std = @import("std");
const geo = @import("geometry.zig");
const Size = geo.Size;
const Rect = geo.Rect;
const Point = geo.Point;

/// An opaque handle to a `calc()` expression owned by the caller. Resolved through the tree's
/// optional `resolveCalcValue(handle, basis) f32` (Taffy's `LayoutPartialTree::resolve_calc_value`).
pub const CalcHandle = usize;

/// Resolves `calc()` handles. `none` resolves every calc value to 0 (like Taffy's default).
pub const Calc = struct {
    ctx: ?*const anyopaque = null,
    func: ?*const fn (ctx: ?*const anyopaque, handle: CalcHandle, basis: f32) f32 = null,

    pub const none: Calc = .{};

    pub inline fn resolve(self: Calc, handle: CalcHandle, basis: f32) f32 {
        const f = self.func orelse return 0;
        return f(self.ctx, handle, basis);
    }
};

/// Port of `CompactLength`: a length, percentage, keyword or calc handle.
pub const Length = struct {
    tag: Tag,
    /// The px value, the percentage as a fraction (0.5 = 50%), the fr value, or the fit-content limit.
    value: f32 = 0,
    /// The calc handle for `calc` and `fit_content_calc`.
    calc_handle: CalcHandle = 0,

    pub const Tag = enum(u8) {
        length,
        percent,
        auto,
        fr,
        content,
        min_content,
        max_content,
        fit_content_px,
        fit_content_percent,
        fit_content_keyword,
        stretch,
        calc,
        fit_content_calc,
    };

    pub const zero: Length = .{ .tag = .length, .value = 0 };
    pub const auto: Length = .{ .tag = .auto };

    pub fn px(v: f32) Length {
        return .{ .tag = .length, .value = v };
    }
    /// `fraction` is 0..1 (50% = 0.5), like Taffy.
    pub fn percent(fraction: f32) Length {
        return .{ .tag = .percent, .value = fraction };
    }
    pub fn fr(v: f32) Length {
        return .{ .tag = .fr, .value = v };
    }
    pub fn calc(handle: CalcHandle) Length {
        return .{ .tag = .calc, .calc_handle = handle };
    }
    pub fn fitContentCalc(handle: CalcHandle) Length {
        return .{ .tag = .fit_content_calc, .calc_handle = handle };
    }
    pub const min_content: Length = .{ .tag = .min_content };
    pub const max_content: Length = .{ .tag = .max_content };
    pub const fit_content: Length = .{ .tag = .fit_content_keyword };
    pub const stretch: Length = .{ .tag = .stretch };
    pub const content: Length = .{ .tag = .content };
    pub fn fitContentPx(limit: f32) Length {
        return .{ .tag = .fit_content_px, .value = limit };
    }
    pub fn fitContentPercent(limit: f32) Length {
        return .{ .tag = .fit_content_percent, .value = limit };
    }

    pub fn isAuto(self: Length) bool {
        return self.tag == .auto;
    }
    pub fn isContent(self: Length) bool {
        return self.tag == .content;
    }
    pub fn isStretch(self: Length) bool {
        return self.tag == .stretch;
    }
    pub fn isFr(self: Length) bool {
        return self.tag == .fr;
    }
    pub fn isZero(self: Length) bool {
        return self.tag == .length and self.value == 0 and !std.math.signbit(self.value);
    }
    pub fn isPlainCalc(self: Length) bool {
        return self.tag == .calc;
    }
    pub fn isFitContentCalc(self: Length) bool {
        return self.tag == .fit_content_calc;
    }
    pub fn hasCalc(self: Length) bool {
        return self.tag == .calc or self.tag == .fit_content_calc;
    }
    pub fn isLengthOrPercentage(self: Length) bool {
        return self.tag == .length or self.tag == .percent;
    }
    pub fn usesPercentage(self: Length) bool {
        return switch (self.tag) {
            .percent, .fit_content_percent, .calc, .fit_content_calc => true,
            else => false,
        };
    }
    /// min-content, max-content, fit-content(…), fit-content, stretch.
    pub fn isSizingKeyword(self: Length) bool {
        return switch (self.tag) {
            .min_content, .max_content, .fit_content_px, .fit_content_percent, .fit_content_keyword, .stretch, .fit_content_calc => true,
            else => false,
        };
    }
    pub fn isFitContent(self: Length) bool {
        return switch (self.tag) {
            .fit_content_px, .fit_content_percent, .fit_content_calc => true,
            else => false,
        };
    }
    pub fn isIntrinsic(self: Length) bool {
        return switch (self.tag) {
            .auto, .min_content, .max_content, .fit_content_px, .fit_content_percent, .fit_content_calc => true,
            else => false,
        };
    }

    /// `MaybeResolve<Option<f32>, Option<f32>>` (the `Dimension` rules, which are a superset of
    /// the `LengthPercentage(Auto)` ones).
    pub fn maybeResolve(self: Length, context: ?f32, c: Calc) ?f32 {
        return switch (self.tag) {
            .auto, .content => null,
            .length => self.value,
            .percent => if (context) |dim| dim * self.value else null,
            .calc => if (context) |dim| c.resolve(self.calc_handle, dim) else null,
            .min_content, .max_content, .fit_content_px, .fit_content_percent, .fit_content_keyword, .stretch, .fit_content_calc => null,
            .fr => null,
        };
    }
    pub fn resolveOrZero(self: Length, context: ?f32, c: Calc) f32 {
        return self.maybeResolve(context, c) orelse 0;
    }
    /// `LengthPercentageAuto::resolve_to_option`.
    pub fn resolveToOption(self: Length, context: f32, c: Calc) ?f32 {
        return switch (self.tag) {
            .length => self.value,
            .percent => context * self.value,
            .auto => null,
            .calc => c.resolve(self.calc_handle, context),
            else => null,
        };
    }
};

pub const LengthPercentage = Length;
pub const LengthPercentageAuto = Length;
pub const Dimension = Length;

pub fn resolveSize(s: Size(Length), context: Size(?f32), c: Calc) Size(?f32) {
    return .{ .width = s.width.maybeResolve(context.width, c), .height = s.height.maybeResolve(context.height, c) };
}
pub fn resolveSizeOrZero(s: Size(Length), context: Size(?f32), c: Calc) Size(f32) {
    return .{ .width = s.width.resolveOrZero(context.width, c), .height = s.height.resolveOrZero(context.height, c) };
}
/// Resolve every side against one basis (padding, border and margins resolve against the width).
pub fn resolveRectOrZero(r: Rect(Length), context: ?f32, c: Calc) Rect(f32) {
    return .{
        .left = r.left.resolveOrZero(context, c),
        .right = r.right.resolveOrZero(context, c),
        .top = r.top.resolveOrZero(context, c),
        .bottom = r.bottom.resolveOrZero(context, c),
    };
}
/// Resolve horizontal sides against the width and vertical sides against the height (`zip_size`).
pub fn resolveRectAgainstSize(r: Rect(Length), context: Size(?f32), c: Calc) Rect(?f32) {
    return .{
        .left = r.left.maybeResolve(context.width, c),
        .right = r.right.maybeResolve(context.width, c),
        .top = r.top.maybeResolve(context.height, c),
        .bottom = r.bottom.maybeResolve(context.height, c),
    };
}
/// `margin.map(|m| m.resolve_to_option(basis))`.
pub fn resolveRectToOption(r: Rect(Length), basis: f32, c: Calc) Rect(?f32) {
    return .{
        .left = r.left.resolveToOption(basis, c),
        .right = r.right.resolveToOption(basis, c),
        .top = r.top.resolveToOption(basis, c),
        .bottom = r.bottom.resolveToOption(basis, c),
    };
}

pub fn sizeAuto() Size(Length) {
    return .{ .width = .auto, .height = .auto };
}
pub fn rectAuto() Rect(Length) {
    return .{ .left = .auto, .right = .auto, .top = .auto, .bottom = .auto };
}
pub fn rectZero() Rect(Length) {
    return .{ .left = .zero, .right = .zero, .top = .zero, .bottom = .zero };
}

/// The amount of space available to a node in an axis.
pub const AvailableSpace = union(enum) {
    definite: f32,
    min_content,
    max_content,

    pub fn isDefinite(self: AvailableSpace) bool {
        return self == .definite;
    }
    pub fn intoOption(self: AvailableSpace) ?f32 {
        return switch (self) {
            .definite => |v| v,
            else => null,
        };
    }
    pub fn unwrapOr(self: AvailableSpace, default: f32) f32 {
        return self.intoOption() orelse default;
    }
    pub fn orElse(self: AvailableSpace, default: AvailableSpace) AvailableSpace {
        return if (self == .definite) self else default;
    }
    pub fn maybeSet(self: AvailableSpace, value: ?f32) AvailableSpace {
        return if (value) |v| .{ .definite = v } else self;
    }
    pub fn fromOption(value: ?f32) AvailableSpace {
        return if (value) |v| .{ .definite = v } else .max_content;
    }
    pub fn computeFreeSpace(self: AvailableSpace, used_space: f32) f32 {
        return switch (self) {
            .max_content => std.math.inf(f32),
            .min_content => 0,
            .definite => |v| v - used_space,
        };
    }
    pub fn eql(a: AvailableSpace, b: AvailableSpace) bool {
        return switch (a) {
            .definite => |x| b == .definite and b.definite == x,
            .min_content => b == .min_content,
            .max_content => b == .max_content,
        };
    }
};

pub fn availableIntoOptions(s: Size(AvailableSpace)) Size(?f32) {
    return .{ .width = s.width.intoOption(), .height = s.height.intoOption() };
}
pub const available_max_content: Size(AvailableSpace) = .{ .width = .max_content, .height = .max_content };
pub const available_min_content: Size(AvailableSpace) = .{ .width = .min_content, .height = .min_content };

pub const Display = enum(u8) {
    block,
    flow_root,
    flex,
    /// CSS grid. Grid layout is milestone M4; until then grid containers are laid out as
    /// `flow-root` (see README "Divergences").
    grid,
    none,
};

pub const BoxGenerationMode = enum { normal, none };

pub const Position = enum(u8) {
    static,
    relative,
    absolute,
    fixed,
    sticky,

    pub fn isOutOfFlow(self: Position) bool {
        return self == .absolute or self == .fixed;
    }
    pub fn isPositioned(self: Position) bool {
        return self != .static;
    }
};

pub const ContainingBlockClaims = struct {
    absolute: bool,
    fixed: bool,

    pub const none: ContainingBlockClaims = .{ .absolute = false, .fixed = false };
    pub const all: ContainingBlockClaims = .{ .absolute = true, .fixed = true };

    pub fn forPosition(self: ContainingBlockClaims, position: Position) bool {
        return switch (position) {
            .absolute => self.absolute,
            .fixed => self.fixed,
            else => false,
        };
    }
};

pub const BoxSizing = enum(u8) { border_box, content_box };

pub const Overflow = enum(u8) {
    visible,
    clip,
    hidden,
    scroll,

    pub fn isScrollContainer(self: Overflow) bool {
        return self == .hidden or self == .scroll;
    }
    pub fn maybeIntoAutomaticMinSize(self: Overflow) ?f32 {
        return if (self.isScrollContainer()) 0 else null;
    }
};

pub const Contain = packed struct(u8) {
    layout: bool = false,
    paint: bool = false,
    _pad: u6 = 0,

    pub const none: Contain = .{};
    pub const content: Contain = .{ .layout = true, .paint = true };

    pub fn establishesIndependentFormattingContext(self: Contain) bool {
        return self.layout or self.paint;
    }
    pub fn suppressesBaseline(self: Contain) bool {
        return self.layout;
    }
    pub fn containsScrollableOverflow(self: Contain) bool {
        return self.layout or self.paint;
    }
};

pub const Direction = enum(u8) {
    ltr,
    rtl,

    pub fn isRtl(self: Direction) bool {
        return self == .rtl;
    }
};

// ---------------------------------------------------------------- alignment

pub const AlignItemsKeyword = enum(u8) { normal, start, end, flex_start, flex_end, self_start, self_end, center, baseline, stretch };
pub const AlignContentKeyword = enum(u8) {
    normal,
    start,
    end,
    flex_start,
    flex_end,
    center,
    stretch,
    space_between,
    space_evenly,
    space_around,

    pub fn reversed(self: AlignContentKeyword) AlignContentKeyword {
        return switch (self) {
            .start => .end,
            .end => .start,
            .flex_start => .flex_end,
            .flex_end => .flex_start,
            .stretch => .end,
            else => self,
        };
    }
};
pub const AlignmentSafety = enum(u8) { default, unsafe, safe };

/// `align-items` / `align-self` / `justify-items` / `justify-self`.
pub const AlignItems = struct {
    keyword: AlignItemsKeyword = .normal,
    safety: AlignmentSafety = .default,

    pub const normal: AlignItems = .{ .keyword = .normal };
    pub const start: AlignItems = .{ .keyword = .start };
    pub const end: AlignItems = .{ .keyword = .end };
    pub const flex_start: AlignItems = .{ .keyword = .flex_start };
    pub const flex_end: AlignItems = .{ .keyword = .flex_end };
    pub const center: AlignItems = .{ .keyword = .center };
    pub const baseline: AlignItems = .{ .keyword = .baseline };
    pub const stretch: AlignItems = .{ .keyword = .stretch };

    pub fn eql(a: AlignItems, b: AlignItems) bool {
        return a.keyword == b.keyword and a.safety == b.safety;
    }
    pub fn isSafe(self: AlignItems) bool {
        return self.safety == .safe;
    }
    pub fn isStretchOrNormal(self: AlignItems) bool {
        return self.keyword == .stretch or self.keyword == .normal;
    }
    /// Resolve `self-start` / `self-end` against the item's own direction.
    pub fn resolveSelfRelative(self: AlignItems, item_direction: Direction, container_direction: Direction, axis_is_inline: bool) AlignItems {
        const flip = axis_is_inline and item_direction != container_direction;
        const kw: AlignItemsKeyword = switch (self.keyword) {
            .self_start => if (flip) .end else .start,
            .self_end => if (flip) .start else .end,
            else => self.keyword,
        };
        return .{ .keyword = kw, .safety = self.safety };
    }
};
pub const AlignSelf = AlignItems;
pub const JustifyItems = AlignItems;
pub const JustifySelf = AlignItems;

/// `align-content` / `justify-content`.
pub const AlignContent = struct {
    keyword: AlignContentKeyword = .normal,
    safety: AlignmentSafety = .default,

    pub const normal: AlignContent = .{ .keyword = .normal };
    pub const start: AlignContent = .{ .keyword = .start };
    pub const end: AlignContent = .{ .keyword = .end };
    pub const flex_start: AlignContent = .{ .keyword = .flex_start };
    pub const flex_end: AlignContent = .{ .keyword = .flex_end };
    pub const center: AlignContent = .{ .keyword = .center };
    pub const stretch: AlignContent = .{ .keyword = .stretch };
    pub const space_between: AlignContent = .{ .keyword = .space_between };
    pub const space_evenly: AlignContent = .{ .keyword = .space_evenly };
    pub const space_around: AlignContent = .{ .keyword = .space_around };

    pub fn eql(a: AlignContent, b: AlignContent) bool {
        return a.keyword == b.keyword and a.safety == b.safety;
    }
    pub fn isSafe(self: AlignContent) bool {
        return self.safety == .safe;
    }
};
pub const JustifyContent = AlignContent;

// ---------------------------------------------------------------- flex

pub const FlexWrap = enum(u8) {
    no_wrap,
    wrap,
    wrap_reverse,
    /// `flex-wrap: balance` (CSS Flexbox Level 2 draft).
    balance,
    balance_reverse,

    pub fn isMultiLine(self: FlexWrap) bool {
        return self != .no_wrap;
    }
    pub fn isReverse(self: FlexWrap) bool {
        return self == .wrap_reverse or self == .balance_reverse;
    }
    pub fn isBalance(self: FlexWrap) bool {
        return self == .balance or self == .balance_reverse;
    }
};

pub const FlexDirection = enum(u8) {
    row,
    column,
    row_reverse,
    column_reverse,

    pub fn isRow(self: FlexDirection) bool {
        return self == .row or self == .row_reverse;
    }
    pub fn isColumn(self: FlexDirection) bool {
        return self == .column or self == .column_reverse;
    }
    pub fn isReverse(self: FlexDirection) bool {
        return self == .row_reverse or self == .column_reverse;
    }
    pub fn mainAxis(self: FlexDirection) geo.AbsoluteAxis {
        return if (self.isRow()) .horizontal else .vertical;
    }
    pub fn crossAxis(self: FlexDirection) geo.AbsoluteAxis {
        return if (self.isRow()) .vertical else .horizontal;
    }
};

// ---------------------------------------------------------------- block / float

pub const TextAlign = enum(u8) { auto, legacy_left, legacy_right, legacy_center };

pub const Float = enum(u8) {
    left,
    right,
    none,

    pub fn isFloated(self: Float) bool {
        return self != .none;
    }
    pub fn floatDirection(self: Float) ?FloatDirection {
        return switch (self) {
            .left => .left,
            .right => .right,
            .none => null,
        };
    }
};

pub const FloatDirection = enum(u1) {
    left = 0,
    right = 1,

    pub fn opposite(self: FloatDirection) FloatDirection {
        return if (self == .left) .right else .left;
    }
};

pub const Clear = enum(u8) { left, right, both, none };

// ---------------------------------------------------------------- Style

/// The layout style of a node (Taffy's `Style`). Defaults follow Taffy, not CSS: `display` is
/// `flex` (Taffy's default with the flexbox feature).
pub const Style = struct {
    display: Display = .flex,
    item_is_table: bool = false,
    item_is_replaced: bool = false,
    item_is_compressible_replaced: bool = false,
    box_sizing: BoxSizing = .border_box,
    direction: Direction = .ltr,

    overflow: Point(Overflow) = .{ .x = .visible, .y = .visible },
    scrollbar_width: f32 = 0,
    contain: Contain = .none,
    float: Float = .none,
    clear: Clear = .none,

    position: Position = .static,
    inset: Rect(Length) = rectAuto(),

    size: Size(Length) = sizeAuto(),
    min_size: Size(Length) = sizeAuto(),
    max_size: Size(Length) = sizeAuto(),
    aspect_ratio: ?f32 = null,

    margin: Rect(Length) = rectZero(),
    padding: Rect(Length) = rectZero(),
    border: Rect(Length) = rectZero(),

    align_items: AlignItems = .normal,
    align_self: ?AlignItems = null,
    justify_items: AlignItems = .normal,
    justify_self: ?AlignItems = null,
    align_content: AlignContent = .normal,
    justify_content: JustifyContent = .normal,
    /// `width` is the column gap, `height` the row gap.
    gap: Size(Length) = .{ .width = .zero, .height = .zero },

    text_align: TextAlign = .auto,

    flex_direction: FlexDirection = .row,
    flex_wrap: FlexWrap = .no_wrap,
    flex_line_count: u16 = 1,
    flex_basis: Length = .auto,
    flex_grow: f32 = 0,
    flex_shrink: f32 = 1,

    // Grid container and item properties are added with grid layout (M4).

    pub const default: Style = .{};

    pub fn boxGenerationMode(self: *const Style) BoxGenerationMode {
        return if (self.display == .none) .none else .normal;
    }
    /// Taffy's `is_block`: only `display: block` (not `flow-root`).
    pub fn isBlock(self: *const Style) bool {
        return self.display == .block;
    }
    pub fn isCompressibleReplaced(self: *const Style) bool {
        return self.item_is_replaced or self.item_is_compressible_replaced;
    }
    pub fn isReplaced(self: *const Style) bool {
        return self.item_is_replaced;
    }
    pub fn isTable(self: *const Style) bool {
        return self.item_is_table;
    }
    pub fn isContainingBlock(self: *const Style) ContainingBlockClaims {
        return .{ .absolute = self.position.isPositioned(), .fixed = false };
    }
};
