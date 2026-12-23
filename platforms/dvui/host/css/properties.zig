//! CSS properties (docs/gpu/styling-css.md 4.6, 4.7, 8; CSS M1): the longhands the
//! engine knows, which inherit, the shorthands and their expansion, and the parse of a
//! longhand's value (after `var()` substitution) into a `PV`.
//!
//! `Support` drives the diagnostics: `full` maps exactly; `approx` maps with a
//! documented approximation (a check line when a non-trivial value wins); `later`
//! is valid CSS the engine does not draw yet (a check line when it wins on a node);
//! `ignored` has no visible effect on the desktop (no line).
const std = @import("std");
const tok = @import("tokenizer.zig");
const values = @import("values.zig");
const Token = tok.Token;
const Comp = values.Comp;
const Iter = values.Iter;

pub const Prop = enum(u8) {
    display,
    position,
    box_sizing,
    overflow_x,
    overflow_y,
    visibility,
    width,
    height,
    min_width,
    min_height,
    max_width,
    max_height,
    flex_direction,
    flex_wrap,
    flex_grow,
    flex_shrink,
    flex_basis,
    align_items,
    align_self,
    align_content,
    justify_content,
    justify_items,
    justify_self,
    row_gap,
    column_gap,
    padding_top,
    padding_right,
    padding_bottom,
    padding_left,
    margin_top,
    margin_right,
    margin_bottom,
    margin_left,
    top,
    right,
    bottom,
    left,
    border_top_width,
    border_right_width,
    border_bottom_width,
    border_left_width,
    border_top_style,
    border_right_style,
    border_bottom_style,
    border_left_style,
    border_top_color,
    border_right_color,
    border_bottom_color,
    border_left_color,
    border_top_left_radius,
    border_top_right_radius,
    border_bottom_right_radius,
    border_bottom_left_radius,
    background_color,
    background_image,
    color,
    opacity,
    box_shadow,
    font_family,
    font_size,
    font_weight,
    font_style,
    line_height,
    text_align,
    text_decoration_line,
    white_space,
    text_overflow,
    cursor,
    transition_property,
    transition_duration,
    transition_timing_function,
    transition_delay,
    z_index,
    aspect_ratio,
    order,
    grid_template_columns,
    grid_template_rows,
    grid_column,
    grid_row,
    // CSS M3 (layout.zig): grid areas and implicit tracks.
    grid_template_areas,
    grid_auto_flow,
    grid_auto_rows,
    grid_auto_columns,
    // Known, drawn later or never (a check line when one wins on a node).
    transform,
    filter,
    backdrop_filter,
    mix_blend_mode,
    clip_path,
    mask,
    letter_spacing,
    word_spacing,
    text_transform,
    text_shadow,
    text_indent,
    font_variant,
    list_style,
    content,
    outline,
    outline_offset,
    accent_color,
    caret_color,
    pointer_events,
    user_select,
    animation,
    float,
    direction,
    writing_mode,
    /// CSS M2: `line-clamp` / `-webkit-line-clamp` (Tailwind's `line-clamp-*`).
    line_clamp,
    // Known and without effect on the desktop.
    tab_size,
    font_feature_settings,
    font_variation_settings,
    text_size_adjust,
    appearance,
    vertical_align,
    border_collapse,
    text_indent_ignored,
    scroll_behavior,
    resize,
    hyphens,
    overflow_wrap,
    word_break,
    text_rendering,
    font_smoothing,
};

pub const N = @typeInfo(Prop).@"enum".field_names.len;

pub const Support = enum { full, approx, later, ignored };

pub fn support(p: Prop) Support {
    return switch (p) {
        .position, .box_sizing, .overflow_x, .overflow_y, .flex_wrap, .flex_shrink, .flex_basis, .align_content, .justify_items, .justify_self, .margin_top, .margin_right, .margin_bottom, .margin_left, .top, .right, .bottom, .left, .border_top_style, .border_right_style, .border_bottom_style, .border_left_style, .background_image, .text_overflow, .transition_timing_function, .transition_delay, .z_index, .aspect_ratio, .order, .grid_template_columns, .grid_template_rows, .grid_column, .grid_row, .grid_template_areas, .grid_auto_flow, .grid_auto_rows, .grid_auto_columns, .visibility => .approx,
        .transform, .filter, .backdrop_filter, .mix_blend_mode, .clip_path, .mask, .letter_spacing, .word_spacing, .text_transform, .text_shadow, .text_indent, .font_variant, .list_style, .content, .outline, .outline_offset, .caret_color, .pointer_events, .user_select, .animation, .float, .direction, .writing_mode, .line_clamp => .later,
        .tab_size, .font_feature_settings, .font_variation_settings, .text_size_adjust, .appearance, .vertical_align, .border_collapse, .text_indent_ignored, .scroll_behavior, .resize, .hyphens, .overflow_wrap, .word_break, .text_rendering, .font_smoothing => .ignored,
        else => .full,
    };
}

pub fn inherited(p: Prop) bool {
    return switch (p) {
        .color, .font_family, .font_size, .font_weight, .font_style, .line_height, .text_align, .white_space, .visibility, .cursor, .letter_spacing, .word_spacing, .text_transform, .text_shadow, .text_indent, .font_variant, .list_style, .caret_color, .accent_color, .pointer_events, .direction, .writing_mode, .tab_size, .font_feature_settings, .font_variation_settings, .text_size_adjust, .border_collapse, .hyphens, .overflow_wrap, .word_break, .text_rendering, .font_smoothing => true,
        else => false,
    };
}

/// The CSS name of a longhand (for dumps and check lines).
pub fn name(p: Prop) []const u8 {
    return names[@backingInt(p)];
}

const names = blk: {
    @setEvalBranchQuota(20000);
    var out: [N][]const u8 = undefined;
    for (@typeInfo(Prop).@"enum".field_names, 0..) |fname, k| {
        var buf: [fname.len]u8 = undefined;
        for (fname, 0..) |c, j| buf[j] = if (c == '_') '-' else c;
        const final = buf;
        out[k] = &final;
    }
    // Names that differ from the enum's.
    out[@backingInt(Prop.text_size_adjust)] = "text-size-adjust";
    out[@backingInt(Prop.text_indent_ignored)] = "text-indent";
    out[@backingInt(Prop.font_smoothing)] = "font-smoothing";
    break :blk out;
};

const longhands = blk: {
    @setEvalBranchQuota(20000);
    var kvs: [N]struct { []const u8, Prop } = undefined;
    var n = 0;
    for (@typeInfo(Prop).@"enum".field_values) |fv| {
        const p: Prop = @fromBackingInt(@intCast(fv));
        if (p == .text_indent_ignored) continue;
        kvs[n] = .{ names[fv], p };
        n += 1;
    }
    break :blk std.StaticStringMap(Prop).initComptime(kvs[0..n]);
};

/// A shorthand and the longhands it sets.
pub const Short = enum {
    padding,
    margin,
    inset,
    border,
    border_width,
    border_style,
    border_color,
    border_top,
    border_right,
    border_bottom,
    border_left,
    border_radius,
    background,
    flex,
    flex_flow,
    gap,
    place_items,
    place_content,
    place_self,
    font,
    text_decoration,
    transition,
    overflow,
    padding_inline,
    padding_block,
    margin_inline,
    margin_block,
    inset_inline,
    inset_block,
    border_inline,
    border_block,
    border_inline_width,
    border_block_width,
    border_inline_color,
    border_block_color,
    border_inline_style,
    border_block_style,
    grid_template,
    /// CSS M3: `grid-area` (row start / column start / row end / column end).
    grid_area,
    white_space_collapse,
    text_wrap,
};

const P = Prop;
pub fn shortLonghands(s: Short) []const Prop {
    return switch (s) {
        .padding => &.{ .padding_top, .padding_right, .padding_bottom, .padding_left },
        .margin => &.{ .margin_top, .margin_right, .margin_bottom, .margin_left },
        .inset => &.{ .top, .right, .bottom, .left },
        .border => &.{ .border_top_width, .border_right_width, .border_bottom_width, .border_left_width, .border_top_style, .border_right_style, .border_bottom_style, .border_left_style, .border_top_color, .border_right_color, .border_bottom_color, .border_left_color },
        .border_width => &.{ .border_top_width, .border_right_width, .border_bottom_width, .border_left_width },
        .border_style => &.{ .border_top_style, .border_right_style, .border_bottom_style, .border_left_style },
        .border_color => &.{ .border_top_color, .border_right_color, .border_bottom_color, .border_left_color },
        .border_top => &.{ .border_top_width, .border_top_style, .border_top_color },
        .border_right => &.{ .border_right_width, .border_right_style, .border_right_color },
        .border_bottom => &.{ .border_bottom_width, .border_bottom_style, .border_bottom_color },
        .border_left => &.{ .border_left_width, .border_left_style, .border_left_color },
        .border_radius => &.{ .border_top_left_radius, .border_top_right_radius, .border_bottom_right_radius, .border_bottom_left_radius },
        .background => &.{ .background_color, .background_image },
        .flex => &.{ .flex_grow, .flex_shrink, .flex_basis },
        .flex_flow => &.{ .flex_direction, .flex_wrap },
        .gap => &.{ .row_gap, .column_gap },
        .place_items => &.{ .align_items, .justify_items },
        .place_content => &.{ .align_content, .justify_content },
        .place_self => &.{ .align_self, .justify_self },
        .font => &.{ .font_style, .font_weight, .font_size, .line_height, .font_family },
        .text_decoration => &.{.text_decoration_line},
        .transition => &.{ .transition_property, .transition_duration, .transition_timing_function, .transition_delay },
        .overflow => &.{ .overflow_x, .overflow_y },
        // Logical properties resolve left to right (no RTL).
        .padding_inline => &.{ .padding_left, .padding_right },
        .padding_block => &.{ .padding_top, .padding_bottom },
        .margin_inline => &.{ .margin_left, .margin_right },
        .margin_block => &.{ .margin_top, .margin_bottom },
        .inset_inline => &.{ .left, .right },
        .inset_block => &.{ .top, .bottom },
        .border_inline => &.{ .border_left_width, .border_right_width, .border_left_style, .border_right_style, .border_left_color, .border_right_color },
        .border_block => &.{ .border_top_width, .border_bottom_width, .border_top_style, .border_bottom_style, .border_top_color, .border_bottom_color },
        .border_inline_width => &.{ .border_left_width, .border_right_width },
        .border_block_width => &.{ .border_top_width, .border_bottom_width },
        .border_inline_color => &.{ .border_left_color, .border_right_color },
        .border_block_color => &.{ .border_top_color, .border_bottom_color },
        .border_inline_style => &.{ .border_left_style, .border_right_style },
        .border_block_style => &.{ .border_top_style, .border_bottom_style },
        .grid_template => &.{ .grid_template_rows, .grid_template_columns },
        .grid_area => &.{ .grid_row, .grid_column },
        .white_space_collapse, .text_wrap => &.{.white_space},
    };
}

const shorts = std.StaticStringMap(Short).initComptime(.{
    .{ "padding", .padding },                       .{ "margin", .margin },                           .{ "inset", .inset },
    .{ "border", .border },                         .{ "border-width", .border_width },               .{ "border-style", .border_style },
    .{ "border-color", .border_color },             .{ "border-top", .border_top },                   .{ "border-right", .border_right },
    .{ "border-bottom", .border_bottom },           .{ "border-left", .border_left },                 .{ "border-radius", .border_radius },
    .{ "background", .background },                 .{ "flex", .flex },                               .{ "flex-flow", .flex_flow },
    .{ "gap", .gap },                               .{ "grid-gap", .gap },                            .{ "place-items", .place_items },
    .{ "place-content", .place_content },           .{ "place-self", .place_self },                   .{ "font", .font },
    .{ "text-decoration", .text_decoration },       .{ "transition", .transition },                   .{ "overflow", .overflow },
    .{ "padding-inline", .padding_inline },         .{ "padding-block", .padding_block },             .{ "margin-inline", .margin_inline },
    .{ "margin-block", .margin_block },             .{ "inset-inline", .inset_inline },               .{ "inset-block", .inset_block },
    .{ "border-inline", .border_inline },           .{ "border-block", .border_block },               .{ "border-inline-width", .border_inline_width },
    .{ "border-block-width", .border_block_width }, .{ "border-inline-color", .border_inline_color }, .{ "border-block-color", .border_block_color },
    .{ "grid-template", .grid_template },           .{ "grid-area", .grid_area },                     .{ "white-space-collapse", .white_space_collapse },
    .{ "text-wrap", .text_wrap },                   .{ "text-wrap-mode", .text_wrap },                .{ "border-inline-style", .border_inline_style },
    .{ "border-block-style", .border_block_style }, .{ "border-inline-start", .border_left },         .{ "border-inline-end", .border_right },
    .{ "border-block-start", .border_top },         .{ "border-block-end", .border_bottom },
});

/// Logical longhands as their physical (left-to-right) property.
const logical = std.StaticStringMap(Prop).initComptime(.{
    .{ "padding-inline-start", P.padding_left },                .{ "padding-inline-end", P.padding_right },
    .{ "padding-block-start", P.padding_top },                  .{ "padding-block-end", P.padding_bottom },
    .{ "margin-inline-start", P.margin_left },                  .{ "margin-inline-end", P.margin_right },
    .{ "margin-block-start", P.margin_top },                    .{ "margin-block-end", P.margin_bottom },
    .{ "inset-inline-start", P.left },                          .{ "inset-inline-end", P.right },
    .{ "inset-block-start", P.top },                            .{ "inset-block-end", P.bottom },
    .{ "border-start-start-radius", P.border_top_left_radius }, .{ "border-start-end-radius", P.border_top_right_radius },
    .{ "border-end-end-radius", P.border_bottom_right_radius }, .{ "border-end-start-radius", P.border_bottom_left_radius },
    .{ "border-inline-start-width", P.border_left_width },      .{ "border-inline-end-width", P.border_right_width },
    .{ "border-block-start-width", P.border_top_width },        .{ "border-block-end-width", P.border_bottom_width },
    .{ "border-inline-start-color", P.border_left_color },      .{ "border-inline-end-color", P.border_right_color },
    .{ "border-block-start-color", P.border_top_color },        .{ "border-block-end-color", P.border_bottom_color },
    .{ "border-inline-start-style", P.border_left_style },      .{ "border-inline-end-style", P.border_right_style },
    .{ "border-block-start-style", P.border_top_style },        .{ "border-block-end-style", P.border_bottom_style },
    .{ "inline-size", P.width },                                .{ "block-size", P.height },
    .{ "min-inline-size", P.min_width },                        .{ "min-block-size", P.min_height },
    .{ "max-inline-size", P.max_width },                        .{ "max-block-size", P.max_height },
    .{ "text-decoration-line", P.text_decoration_line },        .{ "-webkit-text-size-adjust", P.text_size_adjust },
    .{ "-webkit-font-smoothing", P.font_smoothing },            .{ "-moz-osx-font-smoothing", P.font_smoothing },
    .{ "-webkit-tap-highlight-color", P.appearance },           .{ "-webkit-appearance", P.appearance },
    .{ "-webkit-line-clamp", P.line_clamp },                    .{ "-moz-tab-size", P.tab_size },
    .{ "rotate", P.transform },                                 .{ "scale", P.transform },
    .{ "translate", P.transform },                              .{ "mask-image", P.mask },
    .{ "list-style-type", P.list_style },                       .{ "list-style-position", P.list_style },
    .{ "outline-style", P.outline },                            .{ "outline-width", P.outline },
    .{ "outline-color", P.outline },                            .{ "animation-name", P.animation },
    .{ "animation-duration", P.animation },                     .{ "font-variant-numeric", P.font_variant },
    .{ "text-decoration-color", P.text_decoration_line },       .{ "text-decoration-style", P.text_decoration_line },
    .{ "text-decoration-thickness", P.text_decoration_line },   .{ "text-underline-offset", P.text_decoration_line },
    .{ "border-spacing", P.border_collapse },                   .{ "touch-action", P.pointer_events },
    .{ "will-change", P.text_rendering },                       .{ "contain", P.text_rendering },
    .{ "isolation", P.mix_blend_mode },                         .{ "object-fit", P.aspect_ratio },
    .{ "object-position", P.aspect_ratio },                     .{ "flex-basis", P.flex_basis },
});

/// What a declaration name sets.
pub const Target = union(enum) {
    long: Prop,
    short: Short,
    custom,
    unknown,
    /// A vendor-prefixed name the engine does not know: ignored silently.
    vendor,
};

/// A length that must not be negative: a negative literal is invalid; a math function
/// is clamped (CSS Values 4), and one with a percentage is kept for layout to clamp.
fn nonNegative(c: values.Comp, l: values.Lp) ?values.Lp {
    if (l.px >= 0 and l.pct >= 0) return l;
    if (c.head.kind != .function) return null;
    if (l.has_pct) return l;
    return .{};
}

pub fn lookup(n: []const u8) Target {
    if (std.mem.startsWith(u8, n, "--")) return .custom;
    if (longhands.get(n)) |p| return .{ .long = p };
    if (shorts.get(n)) |s| return .{ .short = s };
    if (logical.get(n)) |p| return .{ .long = p };
    if (n.len > 1 and n[0] == '-') return .vendor;
    return .unknown;
}

// ------------------------------------------------------------ values

pub const Shadow = struct { x: f32, y: f32, blur: f32, spread: f32, color: values.Color, inset: bool };

/// A computed longhand value.
pub const PV = union(enum) {
    /// A keyword, lowercase (`flex`, `none`, `center`, `bold`...).
    kw: []const u8,
    lp: values.Lp,
    num: f64,
    color: values.Color,
    ms: f64,
    /// The first visible outer shadow; `count`: visible layers; `inset`: an inset layer.
    shadow: struct { first: ?Shadow, count: u8, inset: bool },
    /// `font-family`: the first family name.
    family: []const u8,
    /// A value the engine keeps as text (later or ignored properties, grid tracks).
    raw: []const Token,

    pub fn isKw(v: PV, k: []const u8) bool {
        return v == .kw and std.mem.eql(u8, v.kw, k);
    }
};

/// The CSS-wide keywords.
pub const Wide = enum { initial, inherit, unset, revert, revert_layer };

pub fn wide(toks: []const Token) ?Wide {
    const t = values.trim(toks);
    if (t.len != 1 or t[0].kind != .ident) return null;
    const eq = std.ascii.eqlIgnoreCase;
    if (eq(t[0].text, "initial")) return .initial;
    if (eq(t[0].text, "inherit")) return .inherit;
    if (eq(t[0].text, "unset")) return .unset;
    if (eq(t[0].text, "revert")) return .revert;
    if (eq(t[0].text, "revert-layer")) return .revert_layer;
    return null;
}

fn kwIn(a: std.mem.Allocator, c: Comp, allowed: []const []const u8) ?PV {
    if (c.head.kind != .ident or c.is_fn) return null;
    for (allowed) |k| if (std.ascii.eqlIgnoreCase(c.head.text, k)) return .{ .kw = std.ascii.allocLowerString(a, k) catch return null };
    return null;
}

fn single(toks: []const Token) ?Comp {
    var it = Iter{ .toks = toks };
    const c = it.next() orelse return null;
    if (!it.done()) return null;
    return c;
}

const align_kws = &[_][]const u8{ "auto", "normal", "start", "end", "flex-start", "flex-end", "self-start", "self-end", "center", "stretch", "baseline", "first", "last", "left", "right", "space-between", "space-around", "space-evenly", "safe", "unsafe", "legacy" };

/// Parse the value of longhand `p` (already substituted). Null: invalid.
pub fn parseLong(a: std.mem.Allocator, p: Prop, toks: []const Token, ctx: values.Ctx) ?PV {
    const t = values.trim(toks);
    if (t.len == 0) return null;
    switch (support(p)) {
        .later, .ignored => {
            // Keep the text; `none`/`normal`/`auto`/`0`/`initial` count as no effect.
            if (single(t)) |c| if (c.head.kind == .ident) return .{ .kw = std.ascii.allocLowerString(a, c.head.text) catch return null };
            if (single(t)) |c| if (c.head.kind == .number and c.head.num == 0) return .{ .kw = "0" };
            return .{ .raw = t };
        },
        else => {},
    }
    switch (p) {
        .display => {
            // `display: inline flex` (two values) as the inner value.
            var it = Iter{ .toks = t };
            var last: ?Comp = null;
            while (it.next()) |c| last = c;
            return kwIn(a, last orelse return null, &.{ "none", "flex", "block", "grid", "contents", "inline", "inline-block", "inline-flex", "inline-grid", "flow-root", "table", "list-item", "table-row", "table-cell" });
        },
        .position => return kwIn(a, single(t) orelse return null, &.{ "static", "relative", "absolute", "fixed", "sticky" }),
        .box_sizing => return kwIn(a, single(t) orelse return null, &.{ "border-box", "content-box" }),
        .overflow_x, .overflow_y => return kwIn(a, single(t) orelse return null, &.{ "visible", "hidden", "clip", "auto", "scroll" }),
        .visibility => return kwIn(a, single(t) orelse return null, &.{ "visible", "hidden", "collapse" }),
        .width, .height, .min_width, .min_height, .max_width, .max_height, .flex_basis, .top, .right, .bottom, .left, .margin_top, .margin_right, .margin_bottom, .margin_left => {
            const c = single(t) orelse return null;
            if (kwIn(a, c, &.{ "auto", "none", "fit-content", "min-content", "max-content", "stretch", "-webkit-fill-available", "content" })) |k| return k;
            const l = values.lengthPct(c, ctx) orelse return null;
            if (!(p == .margin_top or p == .margin_right or p == .margin_bottom or p == .margin_left or p == .top or p == .right or p == .bottom or p == .left))
                return .{ .lp = nonNegative(c, l) orelse return null };
            return .{ .lp = l };
        },
        .padding_top, .padding_right, .padding_bottom, .padding_left, .row_gap, .column_gap => {
            const c = single(t) orelse return null;
            if ((p == .row_gap or p == .column_gap) and c.head.isIdent("normal")) return .{ .lp = .{} };
            const l = values.lengthPct(c, ctx) orelse return null;
            return .{ .lp = nonNegative(c, l) orelse return null };
        },
        .flex_direction => return kwIn(a, single(t) orelse return null, &.{ "row", "row-reverse", "column", "column-reverse" }),
        .flex_wrap => return kwIn(a, single(t) orelse return null, &.{ "nowrap", "wrap", "wrap-reverse" }),
        .flex_grow, .flex_shrink, .opacity, .z_index, .order => {
            const c = single(t) orelse return null;
            if (p == .opacity and c.head.kind == .percentage) return .{ .num = std.math.clamp(c.head.num / 100, 0, 1) };
            if (p == .z_index and c.head.isIdent("auto")) return .{ .kw = "auto" };
            const n = values.number(c, ctx) orelse return null;
            if ((p == .flex_grow or p == .flex_shrink) and n < 0) return null;
            return .{ .num = if (p == .opacity) std.math.clamp(n, 0, 1) else n };
        },
        .align_items, .align_self, .align_content, .justify_content, .justify_items, .justify_self => {
            // `safe center`: the last keyword.
            var it = Iter{ .toks = t };
            var last: ?PV = null;
            while (it.next()) |c| last = kwIn(a, c, align_kws) orelse return null;
            return last;
        },
        .border_top_width, .border_right_width, .border_bottom_width, .border_left_width => {
            const c = single(t) orelse return null;
            if (c.head.isIdent("thin")) return .{ .lp = .{ .px = 1 } };
            if (c.head.isIdent("medium")) return .{ .lp = .{ .px = 3 } };
            if (c.head.isIdent("thick")) return .{ .lp = .{ .px = 5 } };
            const l = values.lengthPct(c, ctx) orelse return null;
            if (l.has_pct or l.px < 0) return null;
            return .{ .lp = l };
        },
        .border_top_style, .border_right_style, .border_bottom_style, .border_left_style => return kwIn(a, single(t) orelse return null, &.{ "none", "hidden", "solid", "dashed", "dotted", "double", "groove", "ridge", "inset", "outset" }),
        .accent_color => {
            const c = single(t) orelse return null;
            if (c.head.isIdent("auto")) return .{ .kw = "auto" };
            return .{ .color = values.colorA(a, c, ctx) orelse return null };
        },
        .border_top_color, .border_right_color, .border_bottom_color, .border_left_color, .background_color, .color => {
            const c = single(t) orelse return null;
            return .{ .color = values.colorA(a, c, ctx) orelse return null };
        },
        .border_top_left_radius, .border_top_right_radius, .border_bottom_right_radius, .border_bottom_left_radius => {
            // `10px 20px` (elliptical): kept as its first radius, approximated.
            var it = Iter{ .toks = t };
            const c = it.next() orelse return null;
            const l = values.lengthPct(c, ctx) orelse return null;
            if (l.px < 0) return null;
            if (it.next()) |c2| {
                const l2 = values.lengthPct(c2, ctx) orelse return null;
                if (!it.done()) return null;
                if (l2.px != l.px or l2.pct != l.pct) return .{ .raw = t };
            }
            return .{ .lp = l };
        },
        .background_image => {
            const c = single(t) orelse return .{ .raw = t };
            if (c.head.isIdent("none")) return .{ .kw = "none" };
            return .{ .raw = t };
        },
        .box_shadow => return shadowList(a, t, ctx),
        .font_family => {
            var it = Iter{ .toks = t };
            const c = it.next() orelse return null;
            if (c.head.kind == .string) return .{ .family = c.head.text };
            if (c.head.kind != .ident) return null;
            // An unquoted family: idents up to the first comma.
            var fam: std.ArrayList(u8) = .empty;
            fam.appendSlice(a, c.head.text) catch return null;
            while (it.next()) |x| {
                if (x.head.kind == .comma) break;
                if (x.head.kind != .ident) return null;
                fam.append(a, ' ') catch return null;
                fam.appendSlice(a, x.head.text) catch return null;
            }
            return .{ .family = fam.items };
        },
        .font_size => {
            const c = single(t) orelse return null;
            const kws = [_]struct { []const u8, f64 }{
                .{ "xx-small", 9 }, .{ "x-small", 10 }, .{ "small", 13 }, .{ "medium", 16 }, .{ "large", 18 }, .{ "x-large", 24 }, .{ "xx-large", 32 }, .{ "xxx-large", 48 },
            };
            for (kws) |k| if (c.head.isIdent(k[0])) return .{ .lp = .{ .px = k[1] * ctx.rem / 16 } };
            if (c.head.isIdent("smaller")) return .{ .lp = .{ .px = ctx.em / 1.2 } };
            if (c.head.isIdent("larger")) return .{ .lp = .{ .px = ctx.em * 1.2 } };
            const l = values.lengthPct(c, ctx) orelse return null;
            if (l.px < 0) return null;
            // A percentage of the parent's size (`ctx.em` is the parent's here).
            return .{ .lp = .{ .px = l.px + l.pct / 100 * ctx.em } };
        },
        .font_weight => {
            const c = single(t) orelse return null;
            if (c.head.isIdent("normal")) return .{ .num = 400 };
            if (c.head.isIdent("bold")) return .{ .num = 700 };
            if (c.head.isIdent("bolder")) return .{ .num = 700 };
            if (c.head.isIdent("lighter")) return .{ .num = 400 };
            const n = values.number(c, ctx) orelse return null;
            if (n < 1 or n > 1000) return null;
            return .{ .num = n };
        },
        .font_style => {
            var it = Iter{ .toks = t };
            const c = it.next() orelse return null;
            return kwIn(a, c, &.{ "normal", "italic", "oblique" });
        },
        .line_height => {
            const c = single(t) orelse return null;
            if (c.head.isIdent("normal")) return .{ .kw = "normal" };
            if (values.number(c, ctx)) |n| return if (n >= 0) PV{ .num = n } else null;
            const l = values.lengthPct(c, ctx) orelse return null;
            // A length or percentage as a factor of the font size.
            return .{ .num = (l.px + l.pct / 100 * ctx.em) / ctx.em };
        },
        .text_align => return kwIn(a, single(t) orelse return null, &.{ "left", "right", "center", "start", "end", "justify", "match-parent" }),
        .text_decoration_line => {
            var it = Iter{ .toks = t };
            var out: ?PV = null;
            while (it.next()) |c| {
                if (values.color(c, ctx) != null and c.head.kind != .ident) continue;
                if (kwIn(a, c, &.{ "none", "underline", "line-through", "overline" })) |k| {
                    if (out == null or out.?.isKw("none")) out = k;
                    continue;
                }
                if (kwIn(a, c, &.{ "solid", "double", "dotted", "dashed", "wavy", "auto", "from-font" })) |_| continue;
                if (values.color(c, ctx) != null) continue;
                if (values.lengthPct(c, ctx) != null) continue;
                return null;
            }
            return out;
        },
        .white_space => return kwIn(a, single(t) orelse return null, &.{ "normal", "nowrap", "pre", "pre-wrap", "pre-line", "break-spaces", "wrap", "collapse", "preserve", "balance", "pretty", "stable" }),
        .text_overflow => return kwIn(a, single(t) orelse return null, &.{ "clip", "ellipsis" }),
        .cursor => {
            // `url(..) x y, pointer`: the last keyword.
            var it = Iter{ .toks = t };
            var last: ?Comp = null;
            while (it.next()) |c| last = c;
            const c = last orelse return null;
            if (c.head.kind != .ident) return null;
            return .{ .kw = std.ascii.allocLowerString(a, c.head.text) catch return null };
        },
        .transition_property => {
            const c = single(t) orelse return .{ .raw = t };
            if (c.head.kind == .ident) return .{ .kw = std.ascii.allocLowerString(a, c.head.text) catch return null };
            return .{ .raw = t };
        },
        .transition_duration, .transition_delay => {
            // A list: the first time (one duration for every property on the desktop).
            var it = Iter{ .toks = t };
            const c = it.next() orelse return null;
            return .{ .ms = values.timeOf(c, ctx) orelse return null };
        },
        .transition_timing_function, .grid_template_columns, .grid_template_rows, .grid_column, .grid_row, .aspect_ratio, .grid_template_areas, .grid_auto_flow, .grid_auto_rows, .grid_auto_columns => {
            if (single(t)) |c| if (c.head.kind == .ident) return .{ .kw = std.ascii.allocLowerString(a, c.head.text) catch return null };
            return .{ .raw = t };
        },
        else => return .{ .raw = t },
    }
}

/// A `box-shadow` list as DVUI can draw it: one outer shadow. Transparent layers
/// (Tailwind's `0 0 #0000` placeholders) are dropped. Visible outer layers of one
/// colour (Tailwind's `shadow-*` scales: two or three layers of `rgb(0 0 0 / a)`) are
/// merged into one: the geometry of the widest layer, with the layers' alphas composed
/// (`1 - (1 - a1)(1 - a2)`). `count` is the number of layers left after that merge:
/// more than one (different colours, a ring next to a shadow) is an approximation.
fn shadowList(a: std.mem.Allocator, t: []const Token, ctx: values.Ctx) ?PV {
    if (single(t)) |c| if (c.head.isIdent("none")) return .{ .shadow = .{ .first = null, .count = 0, .inset = false } };
    const layers = values.splitCommas(a, t) catch return null;
    var first: ?Shadow = null;
    var count: u8 = 0;
    var any_inset = false;
    for (layers) |l| {
        var it = Iter{ .toks = l };
        var lens: [4]f32 = .{ 0, 0, 0, 0 };
        var nl: usize = 0;
        var col: values.Color = .current;
        var inset = false;
        while (it.next()) |c| {
            if (c.head.isIdent("inset")) {
                inset = true;
                continue;
            }
            if (values.lengthPct(c, ctx)) |len| {
                if (nl == 4 or len.has_pct) return null;
                lens[nl] = @floatCast(len.px);
                nl += 1;
                continue;
            }
            col = values.colorA(a, c, ctx) orelse return null;
        }
        if (nl < 2) return null;
        // Transparent layers (Tailwind's `0 0 #0000`) draw nothing.
        const visible = switch (col) {
            .rgba => |v| v[3] != 0,
            else => true,
        };
        if (!visible) continue;
        if (inset) {
            any_inset = true;
            continue;
        }
        const layer = Shadow{ .x = lens[0], .y = lens[1], .blur = lens[2], .spread = lens[3], .color = col, .inset = false };
        if (first) |*f| if (sameHue(f.color, col)) {
            // Merge: compose the alphas, keep the wider layer's geometry.
            var merged = if (layer.blur + layer.spread > f.blur + f.spread) layer else f.*;
            if (f.color == .rgba and col == .rgba) {
                const a1: f32 = @as(f32, @floatFromInt(f.color.rgba[3])) / 255;
                const a2: f32 = @as(f32, @floatFromInt(col.rgba[3])) / 255;
                var rgba = col.rgba;
                rgba[3] = @intFromFloat(@round(std.math.clamp(1 - (1 - a1) * (1 - a2), 0, 1) * 255));
                merged.color = .{ .rgba = rgba };
            }
            f.* = merged;
            continue;
        };
        count +|= 1;
        if (first == null) first = layer;
    }
    return .{ .shadow = .{ .first = first, .count = count, .inset = any_inset } };
}

/// Two shadow colours that differ at most in alpha (or the same role).
fn sameHue(x: values.Color, y: values.Color) bool {
    return switch (x) {
        .rgba => |v| y == .rgba and v[0] == y.rgba[0] and v[1] == y.rgba[1] and v[2] == y.rgba[2],
        .token => |s| y == .token and std.mem.eql(u8, s, y.token),
        .current => y == .current,
        .current_a => |al| y == .current_a and al == y.current_a,
    };
}

/// Expand shorthand `s` over `toks` into its longhands. Null: invalid.
pub fn parseShort(a: std.mem.Allocator, s: Short, toks: []const Token, ctx: values.Ctx) ?[]const struct { Prop, PV } {
    const Out = struct { Prop, PV };
    var out: std.ArrayList(Out) = .empty;
    const t = values.trim(toks);
    if (t.len == 0) return null;
    const add = struct {
        fn f(o: *std.ArrayList(Out), al: std.mem.Allocator, p: Prop, v: PV) void {
            o.append(al, .{ p, v }) catch {};
        }
    }.f;
    switch (s) {
        .padding, .margin, .inset, .border_width, .border_style, .border_color, .border_radius => {
            const lh = shortLonghands(s);
            var vs: [4]PV = undefined;
            var n: usize = 0;
            var it = Iter{ .toks = t };
            var start: usize = 0;
            while (true) {
                const before = it.i;
                const c = it.next() orelse break;
                if (s == .border_radius and c.head.isDelim('/')) return null; // elliptical: unsupported shape
                _ = before;
                if (n == 4) return null;
                const sub = t[start..it.i];
                start = it.i;
                vs[n] = parseLong(a, lh[n % 4], sub, ctx) orelse return null;
                n += 1;
            }
            if (n == 0) return null;
            const map: [4]usize = switch (n) {
                1 => .{ 0, 0, 0, 0 },
                2 => .{ 0, 1, 0, 1 },
                3 => .{ 0, 1, 2, 1 },
                else => .{ 0, 1, 2, 3 },
            };
            for (lh, 0..) |p, k| add(&out, a, p, vs[map[k]]);
        },
        .padding_inline, .padding_block, .margin_inline, .margin_block, .inset_inline, .inset_block, .border_inline_width, .border_block_width, .border_inline_color, .border_block_color, .border_inline_style, .border_block_style, .gap, .place_items, .place_content, .place_self, .overflow => {
            const lh = shortLonghands(s);
            var it = Iter{ .toks = t };
            var vs: [2]PV = undefined;
            var n: usize = 0;
            var start: usize = 0;
            while (it.next()) |_| {
                if (n == 2) return null;
                vs[n] = parseLong(a, lh[n], t[start..it.i], ctx) orelse return null;
                start = it.i;
                n += 1;
            }
            if (n == 0) return null;
            add(&out, a, lh[0], vs[0]);
            add(&out, a, lh[1], if (n == 2) vs[1] else vs[0]);
        },
        .border, .border_top, .border_right, .border_bottom, .border_left, .border_inline, .border_block => {
            var width: PV = .{ .lp = .{ .px = 3 } };
            var style: PV = .{ .kw = "none" };
            var col: PV = .{ .color = .current };
            var it = Iter{ .toks = t };
            var start: usize = 0;
            while (it.next()) |c| {
                const sub = t[start..it.i];
                start = it.i;
                if (parseLong(a, .border_top_style, sub, ctx)) |v| {
                    style = v;
                } else if (c.head.isIdent("none")) {
                    style = .{ .kw = "none" };
                } else if (parseLong(a, .border_top_width, sub, ctx)) |v| {
                    width = v;
                } else if (values.colorA(a, c, ctx)) |cc| {
                    col = .{ .color = cc };
                } else return null;
            }
            for (shortLonghands(s)) |p| {
                const nm = name(p);
                if (std.mem.endsWith(u8, nm, "-width")) add(&out, a, p, width) else if (std.mem.endsWith(u8, nm, "-style")) add(&out, a, p, style) else add(&out, a, p, col);
            }
        },
        .background => {
            // A color layer; any image is kept for the "later" check.
            var it = Iter{ .toks = t };
            var col: PV = .{ .color = .{ .rgba = .{ 0, 0, 0, 0 } } };
            var img: PV = .{ .kw = "none" };
            var start: usize = 0;
            while (it.next()) |c| {
                const sub = t[start..it.i];
                start = it.i;
                _ = sub;
                if (c.head.isIdent("none")) continue;
                if (values.colorA(a, c, ctx)) |cc| {
                    col = .{ .color = cc };
                    continue;
                }
                img = .{ .raw = t };
            }
            add(&out, a, .background_color, col);
            add(&out, a, .background_image, img);
        },
        .flex => {
            var it = Iter{ .toks = t };
            const first = it.next() orelse return null;
            if (it.done() and first.head.isIdent("none")) {
                add(&out, a, .flex_grow, .{ .num = 0 });
                add(&out, a, .flex_shrink, .{ .num = 0 });
                add(&out, a, .flex_basis, .{ .kw = "auto" });
            } else if (it.done() and first.head.isIdent("auto")) {
                add(&out, a, .flex_grow, .{ .num = 1 });
                add(&out, a, .flex_shrink, .{ .num = 1 });
                add(&out, a, .flex_basis, .{ .kw = "auto" });
            } else {
                var grow: ?f64 = null;
                var shrink: ?f64 = null;
                var basis: ?PV = null;
                var it2 = Iter{ .toks = t };
                var start: usize = 0;
                while (it2.next()) |c| {
                    const sub = t[start..it2.i];
                    start = it2.i;
                    if (c.head.kind == .number and (grow == null or shrink == null) and basis == null) {
                        if (grow == null) grow = c.head.num else shrink = c.head.num;
                        continue;
                    }
                    if (basis == null) {
                        basis = parseLong(a, .flex_basis, sub, ctx) orelse return null;
                        continue;
                    }
                    return null;
                }
                add(&out, a, .flex_grow, .{ .num = grow orelse 1 });
                add(&out, a, .flex_shrink, .{ .num = shrink orelse 1 });
                add(&out, a, .flex_basis, basis orelse PV{ .lp = .{ .pct = 0, .has_pct = true, .has_px = false } });
            }
        },
        .flex_flow => {
            var it = Iter{ .toks = t };
            var dir: PV = .{ .kw = "row" };
            var wrap: PV = .{ .kw = "nowrap" };
            var start: usize = 0;
            while (it.next()) |_| {
                const sub = t[start..it.i];
                start = it.i;
                if (parseLong(a, .flex_direction, sub, ctx)) |v| dir = v else if (parseLong(a, .flex_wrap, sub, ctx)) |v| wrap = v else return null;
            }
            add(&out, a, .flex_direction, dir);
            add(&out, a, .flex_wrap, wrap);
        },
        .font => {
            // [style] [weight] size[/line-height] family
            var it = Iter{ .toks = t };
            var style: PV = .{ .kw = "normal" };
            var weight: PV = .{ .num = 400 };
            var size: ?PV = null;
            var lh: PV = .{ .kw = "normal" };
            var start: usize = 0;
            var fam_start: ?usize = null;
            while (it.next()) |c| {
                const sub = t[start..it.i];
                start = it.i;
                if (size == null) {
                    if (c.head.isIdent("normal")) continue;
                    if (parseLong(a, .font_style, sub, ctx)) |v| {
                        style = v;
                        continue;
                    }
                    if (c.head.kind != .dimension and c.head.kind != .percentage) if (parseLong(a, .font_weight, sub, ctx)) |v| {
                        weight = v;
                        continue;
                    };
                    size = parseLong(a, .font_size, sub, ctx) orelse return null;
                    if (it.peekKind()) |k| if (k == .delim) {
                        const sl = it.next().?;
                        if (!sl.head.isDelim('/')) return null;
                        const l0 = it.i;
                        _ = it.next() orelse return null;
                        lh = parseLong(a, .line_height, t[l0..it.i], ctx) orelse return null;
                        start = it.i;
                    };
                    fam_start = start;
                    continue;
                }
            }
            const fs = fam_start orelse return null;
            const fam = parseLong(a, .font_family, t[fs..], ctx) orelse return null;
            add(&out, a, .font_style, style);
            add(&out, a, .font_weight, weight);
            add(&out, a, .font_size, size.?);
            add(&out, a, .line_height, lh);
            add(&out, a, .font_family, fam);
        },
        .text_decoration => {
            add(&out, a, .text_decoration_line, parseLong(a, .text_decoration_line, t, ctx) orelse return null);
        },
        .transition => {
            // The first layer: property, duration, timing, delay.
            const layers = values.splitCommas(a, t) catch return null;
            var prop_: PV = .{ .kw = "all" };
            var dur: ?f64 = null;
            var delay: f64 = 0;
            var timing: PV = .{ .kw = "ease" };
            var it = Iter{ .toks = layers[0] };
            while (it.next()) |c| {
                if (values.timeOf(c, ctx)) |ms| {
                    if (dur == null) dur = ms else delay = ms;
                    continue;
                }
                if (c.is_fn) {
                    timing = .{ .raw = layers[0] };
                    continue;
                }
                if (c.head.kind != .ident) return null;
                const low = std.ascii.allocLowerString(a, c.head.text) catch return null;
                if (std.mem.eql(u8, low, "ease") or std.mem.eql(u8, low, "linear") or std.mem.startsWith(u8, low, "ease-") or std.mem.eql(u8, low, "step-start") or std.mem.eql(u8, low, "step-end")) {
                    timing = .{ .kw = low };
                } else prop_ = .{ .kw = low };
            }
            add(&out, a, .transition_property, prop_);
            add(&out, a, .transition_duration, .{ .ms = dur orelse 0 });
            add(&out, a, .transition_timing_function, timing);
            add(&out, a, .transition_delay, .{ .ms = delay });
        },
        .grid_template => {
            add(&out, a, .grid_template_rows, .{ .raw = t });
            add(&out, a, .grid_template_columns, .{ .raw = t });
        },
        // CSS M3: `grid-area: a` or `rs / cs / re / ce` as `grid-row: rs / re` and
        // `grid-column: cs / ce` (a missing side repeats a name, else `auto`).
        .grid_area => {
            var parts: [4][]const Token = .{ &.{}, &.{}, &.{}, &.{} };
            var k: usize = 0;
            var start: usize = 0;
            for (t, 0..) |x, i| if (x.isDelim('/') and k < 3) {
                parts[k] = values.trim(t[start..i]);
                k += 1;
                start = i + 1;
            };
            parts[k] = values.trim(t[start..]);
            const auto_ = &[_]Token{.{ .kind = .ident, .text = "auto" }};
            const named = struct {
                fn f(x: []const Token) bool {
                    return x.len == 1 and x[0].kind == .ident and !x[0].isIdent("auto") and !x[0].isIdent("span");
                }
            }.f;
            const rs = parts[0];
            const cs = if (k >= 1) parts[1] else if (named(rs)) rs else auto_;
            const re = if (k >= 2) parts[2] else if (named(rs)) rs else auto_;
            const ce = if (k >= 3) parts[3] else if (named(cs)) cs else auto_;
            const join = struct {
                fn f(al: std.mem.Allocator, x: []const Token, y: []const Token) ?[]const Token {
                    const o = al.alloc(Token, x.len + y.len + 1) catch return null;
                    @memcpy(o[0..x.len], x);
                    o[x.len] = .{ .kind = .delim, .text = "/" };
                    @memcpy(o[x.len + 1 ..], y);
                    return o;
                }
            }.f;
            add(&out, a, .grid_row, .{ .raw = join(a, rs, re) orelse return null });
            add(&out, a, .grid_column, .{ .raw = join(a, cs, ce) orelse return null });
        },
        .white_space_collapse, .text_wrap => {
            add(&out, a, .white_space, parseLong(a, .white_space, t, ctx) orelse return null);
        },
    }
    return out.items;
}

const tt = std.testing;

test "property names, shorthands" {
    var arena = std.heap.ArenaAllocator.init(tt.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tt.expectEqual(Target{ .long = .background_color }, lookup("background-color"));
    try tt.expectEqual(Target{ .short = .padding }, lookup("padding"));
    try tt.expectEqual(Target{ .long = .padding_left }, lookup("padding-inline-start"));
    try tt.expectEqual(Target.custom, lookup("--tw-shadow"));
    try tt.expectEqual(Target.vendor, lookup("-webkit-text-stroke"));
    try tt.expectEqual(Target.unknown, lookup("colr"));
    try tt.expectEqualStrings("border-top-left-radius", name(.border_top_left_radius));
    const ctx = values.Ctx{};
    const pad = parseShort(a, .padding, try tok.tokenize(a, "4px 8px"), ctx).?;
    try tt.expectEqual(@as(f64, 8), pad[1][1].lp.px);
    try tt.expectEqual(@as(f64, 4), pad[2][1].lp.px);
    const b = parseShort(a, .border, try tok.tokenize(a, "1px solid red"), ctx).?;
    try tt.expectEqual(@as(usize, 12), b.len);
    const f = parseShort(a, .flex, try tok.tokenize(a, "1"), ctx).?;
    try tt.expectEqual(@as(f64, 1), f[0][1].num);
    const sh = parseLong(a, .box_shadow, try tok.tokenize(a, "0 0 #0000, 0 1px 3px 0 rgb(0 0 0 / 0.1), 0 1px 2px -1px rgb(0 0 0 / 0.1)"), ctx).?;
    // Tailwind's `shadow-sm`: two black layers merged into one, alphas composed.
    try tt.expectEqual(@as(u8, 1), sh.shadow.count);
    try tt.expectEqual(@as(f32, 3), sh.shadow.first.?.blur);
    try tt.expectEqual(@as(u8, 49), sh.shadow.first.?.color.rgba[3]);
    const ring = parseLong(a, .box_shadow, try tok.tokenize(a, "0 0 0 2px #3b82f6, 0 1px 3px 0 rgb(0 0 0 / 0.1)"), ctx).?;
    try tt.expectEqual(@as(u8, 2), ring.shadow.count);
    try tt.expectEqual(@as(f32, 2), ring.shadow.first.?.spread);
    const fo = parseShort(a, .font, try tok.tokenize(a, "italic bold 12px/1.5 \"Hack\", monospace"), ctx).?;
    try tt.expectEqualStrings("Hack", fo[4][1].family);
    try tt.expectEqual(@as(f64, 1.5), fo[3][1].num);
    try tt.expect(parseLong(a, .width, try tok.tokenize(a, "-4px"), ctx) == null);
    try tt.expectEqual(@as(f64, 0.5), parseLong(a, .opacity, try tok.tokenize(a, "50%"), ctx).?.num);
}
