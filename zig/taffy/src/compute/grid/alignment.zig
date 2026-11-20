//! Track alignment and grid item alignment (port of taffy/src/compute/grid/alignment.rs).

const std = @import("std");
const geo = @import("../../geometry.zig");
const style_mod = @import("../../style.zig");
const tree_mod = @import("../../tree.zig");
const common = @import("../common.zig");
const mm = @import("../../math.zig");
const types = @import("types.zig");
const Size = geo.Size;
const Rect = geo.Rect;
const Point = geo.Point;
const Line = geo.Line;
const fmax = geo.fmax;
const AlignItems = style_mod.AlignItems;
const AlignContent = style_mod.AlignContent;
const AvailableSpace = style_mod.AvailableSpace;
const Direction = style_mod.Direction;
const Position = style_mod.Position;
const NodeId = tree_mod.NodeId;
const Error = tree_mod.Error;
const Layout = tree_mod.Layout;
const OofCandidates = tree_mod.OofCandidates;
const GridTrack = types.GridTrack;

pub fn alignTracks(content_box_size: f32, padding: Line(f32), border: Line(f32), tracks: []GridTrack, style: AlignContent, axis_is_reversed: bool) void {
    var used: f32 = 0;
    for (tracks) |t| used += t.base_size;
    const free_space = content_box_size - used;
    const origin = padding.start + border.start;
    var num_tracks: usize = 0;
    var i: usize = 1;
    while (i < tracks.len) : (i += 2) {
        if (!tracks[i].is_collapsed) num_tracks += 1;
    }
    const gap: f32 = 0;
    var alignment = common.applyAlignmentFallback(free_space, num_tracks, style);
    if (axis_is_reversed) alignment = alignment.reversed();
    const empty_offset: f32 = if (num_tracks == 0) common.computeAlignmentOffset(free_space, num_tracks, gap, alignment, false, true) else 0;
    var total = origin + empty_offset;
    var seen = false;
    for (0..tracks.len) |k| {
        const track = if (axis_is_reversed) &tracks[tracks.len - 1 - k] else &tracks[k];
        const is_gutter = k % 2 == 0;
        const non_collapsed = !is_gutter and !track.is_collapsed;
        const is_first = non_collapsed and !seen;
        const offset: f32 = if (non_collapsed) common.computeAlignmentOffset(free_space, num_tracks, gap, alignment, false, is_first) else 0;
        track.offset = total + offset;
        total = total + offset + track.base_size;
        if (non_collapsed) seen = true;
    }
}

pub const PositionedItem = struct {
    overflow_contribution: Rect(f32),
    y_position: f32,
    height: f32,
    baseline: ?f32,
};

pub fn alignAndPositionItem(
    tree: anytype,
    node: NodeId,
    order: u32,
    grid_area: Rect(f32),
    containing_block_size: Size(f32),
    container_justify_items: AlignItems,
    container_align_items: AlignItems,
    baseline_shim: f32,
    direction: Direction,
    padding_box_inset: Rect(f32),
    overflow_container: *const common.ScrollableOverflowContainer,
    bubbled: *OofCandidates,
) Error!PositionedItem {
    const gpa = tree.allocator();
    const c = common.calcOf(tree);
    const grid_area_size: Size(f32) = .{ .width = grid_area.right - grid_area.left, .height = grid_area.bottom - grid_area.top };
    const st = tree.getStyle(node);
    const overflow = st.overflow;
    const contain = st.contain;
    const scrollbar_width = st.scrollbar_width;
    const aspect_ratio = st.aspect_ratio;
    const is_replaced = st.isReplaced();
    const justify_self = (st.justify_self orelse container_justify_items).resolveSelfRelative(st.direction, direction, true);
    const align_self = (st.align_self orelse container_align_items).resolveSelfRelative(st.direction, direction, false);
    const position = st.position;
    const inset_h: Line(?f32) = .{ .start = st.inset.left.resolveToOption(containing_block_size.width, c), .end = st.inset.right.resolveToOption(containing_block_size.width, c) };
    const inset_v: Line(?f32) = .{ .start = st.inset.top.resolveToOption(containing_block_size.height, c), .end = st.inset.bottom.resolveToOption(containing_block_size.height, c) };
    const padding = style_mod.resolveRectOrZero(st.padding, containing_block_size.width, c);
    const border = style_mod.resolveRectOrZero(st.border, containing_block_size.width, c);
    const pb = padding.add(border).sumAxes();
    const bsa = if (st.box_sizing == .content_box) pb else geo.size_zero;
    const size_style = st.size;
    const cbs = containing_block_size.toOptional();
    const inherent = mm.maybeAdd(style_mod.resolveSize(size_style, cbs, c).maybeApplyAspectRatio(aspect_ratio), bsa);
    const min_size = mm.maybeMax(mm.maybeAdd(style_mod.resolveSize(st.min_size, cbs, c), bsa).orElse(pb.toOptional()), pb).maybeApplyAspectRatio(aspect_ratio);
    const max_size = mm.maybeAdd(style_mod.resolveSize(st.max_size, cbs, c).maybeApplyAspectRatio(aspect_ratio), bsa);

    const h_align: AlignItems = if (justify_self.keyword == .normal)
        (if (inherent.width != null or size_style.width.isSizingKeyword() or is_replaced) AlignItems.start else AlignItems.stretch)
    else
        justify_self;
    const v_align: AlignItems = if (align_self.keyword == .normal)
        (if (inherent.height != null or size_style.height.isSizingKeyword() or aspect_ratio != null or is_replaced) AlignItems.start else AlignItems.stretch)
    else
        align_self;

    const margin = style_mod.resolveRectToOption(st.margin, containing_block_size.width, c);
    const gam: Size(f32) = .{
        .width = fmax(mm.maybeSub(mm.maybeSub(grid_area_size.width, margin.left), margin.right), 0),
        .height = fmax(mm.maybeSub(mm.maybeSub(grid_area_size.height, margin.top), margin.bottom) - baseline_shim, 0),
    };
    const keyword_width: ?common.SizingKeywordResolution = if (inherent.width == null) common.resolveSizingKeyword(size_style.width, gam.width, containing_block_size.width, c) else null;
    const keyword_height: ?common.SizingKeywordResolution = if (inherent.height == null) common.resolveSizingKeyword(size_style.height, gam.height, containing_block_size.height, c) else null;

    var keyword_measured = geo.size_none;
    if (keyword_width != null and keyword_width.? == .measure and keyword_height != null and keyword_height.? == .measure and !position.isOutOfFlow()) {
        const s = try common.measureChildSizeBoth(tree, node, geo.size_none, cbs, .{ .width = keyword_width.?.measure, .height = keyword_height.?.measure }, .inherent_size, geo.line_false);
        keyword_measured = s.toOptional();
    }

    const width0: ?f32 = inherent.width orelse w: {
        if (position.isOutOfFlow()) {
            if (inset_h.start) |l| if (inset_h.end) |r| break :w fmax(gam.width - l - r, 0);
        }
        if (keyword_width) |kw| switch (kw) {
            .exact => |v| break :w v,
            .measure => |aw| break :w keyword_measured.width orelse try common.measureChildSize(tree, node, geo.size_none, cbs, .{ .width = aw, .height = .{ .definite = gam.height } }, .inherent_size, .horizontal, geo.line_false),
        };
        if (margin.left != null and margin.right != null and h_align.eql(.stretch) and !position.isOutOfFlow()) break :w gam.width;
        break :w null;
    };
    const s1 = (Size(?f32){ .width = width0, .height = inherent.height }).maybeApplyAspectRatio(aspect_ratio);
    const height0: ?f32 = s1.height orelse h: {
        if (position.isOutOfFlow()) {
            if (inset_v.start) |t| if (inset_v.end) |b| break :h fmax(gam.height - t - b, 0);
        }
        if (keyword_height) |kh| switch (kh) {
            .exact => |v| break :h v,
            .measure => |ah| break :h keyword_measured.height orelse try common.measureChildSize(tree, node, .{ .width = s1.width, .height = null }, cbs, .{ .width = .{ .definite = s1.width orelse gam.width }, .height = ah }, .inherent_size, .vertical, geo.line_false),
        };
        if (margin.top != null and margin.bottom != null and v_align.eql(.stretch) and !position.isOutOfFlow()) break :h gam.height;
        break :h null;
    };
    const s2 = mm.maybeClamp((Size(?f32){ .width = s1.width, .height = height0 }).maybeApplyAspectRatio(aspect_ratio), min_size, max_size);

    const gam_avail: Size(AvailableSpace) = .{ .width = .{ .definite = gam.width }, .height = .{ .definite = gam.height } };
    const size: Size(?f32) = if (position.isOutOfFlow() and (s2.width == null or s2.height == null))
        (try common.measureChildSizeBoth(tree, node, s2, cbs, gam_avail, .inherent_size, geo.line_false)).toOptional()
    else
        s2;

    var out = try common.performChildLayout(tree, node, size, cbs, gam_avail, .inherent_size, geo.line_false);
    defer out.deinit(gpa);
    const final = mm.maybeClamp(Size(f32){ .width = size.width orelse out.size.width, .height = size.height orelse out.size.height }, min_size, max_size);
    const width = final.width;
    const height = final.height;

    const xr = alignItemWithinArea(.{ .start = grid_area.left, .end = grid_area.right }, h_align, width, position, inset_h, .{ .start = margin.left, .end = margin.right }, 0, direction);
    const yr = alignItemWithinArea(.{ .start = grid_area.top, .end = grid_area.bottom }, v_align, height, position, inset_v, .{ .start = margin.top, .end = margin.bottom }, baseline_shim, .ltr);
    const x = xr.offset + relativeOffset(position, inset_h, direction);
    const y = yr.offset + relativeOffset(position, inset_v, .ltr);
    const scrollbar_size: Size(f32) = .{
        .width = if (overflow.y == .scroll) scrollbar_width else 0,
        .height = if (overflow.x == .scroll) scrollbar_width else 0,
    };
    const resolved_margin: Rect(f32) = .{ .left = xr.margin.start, .right = xr.margin.end, .top = yr.margin.start, .bottom = yr.margin.end };
    var item_candidates = out.oof_candidates.take();
    if (!item_candidates.isEmpty()) {
        item_candidates.translate(.{ .x = x, .y = y });
        try bubbled.append(gpa, &item_candidates);
    }
    tree.setUnroundedLayout(node, &.{
        .order = order,
        .location = .{ .x = x, .y = y },
        .size = .{ .width = width, .height = height },
        .scrollable_overflow_rect = out.scrollable_overflow_rect,
        .scrollbar_size = scrollbar_size,
        .padding = padding,
        .border = border,
        .margin = resolved_margin,
    });
    const contribution = common.computeScrollableOverflowContribution(
        .{ .x = x - padding_box_inset.left, .y = y - padding_box_inset.top },
        .{ .width = width, .height = height },
        out.scrollable_overflow_rect.rect(),
        border,
        overflow,
        contain,
        overflow_container,
        resolved_margin,
    );
    return .{
        .overflow_contribution = contribution,
        .y_position = yr.offset,
        .height = height,
        .baseline = common.childFirstBaseline(out.baselines.first, height, overflow.y),
    };
}

const Aligned = struct { offset: f32, margin: Line(f32) };

fn alignItemWithinArea(grid_area: Line(f32), alignment: AlignItems, resolved_size: f32, position: Position, inset: Line(?f32), margin: Line(?f32), baseline_shim: f32, direction: Direction) Aligned {
    const non_auto: Line(f32) = .{ .start = (margin.start orelse 0) + baseline_shim, .end = margin.end orelse 0 };
    const area_size = fmax(grid_area.end - grid_area.start, 0);
    const free_space = fmax(area_size - resolved_size - (non_auto.start + non_auto.end), 0);
    const auto_count: u8 = @as(u8, @intFromBool(margin.start == null)) + @intFromBool(margin.end == null);
    const auto_size: f32 = if (auto_count > 0) free_space / @as(f32, @floatFromInt(auto_count)) else 0;
    const resolved: Line(f32) = .{ .start = (margin.start orelse auto_size) + baseline_shim, .end = margin.end orelse auto_size };
    const overflows = resolved_size + (non_auto.start + non_auto.end) > area_size;
    const kw = common.resolveSelfAlignmentSafety(alignment, overflows);
    const aligned: f32 = switch (kw) {
        .start, .flex_start, .baseline, .stretch => if (direction.isRtl()) area_size - resolved_size - resolved.end else resolved.start,
        .end, .flex_end => if (direction.isRtl()) resolved.start else area_size - resolved_size - resolved.end,
        .center => (area_size - resolved_size + resolved.start - resolved.end) / 2,
        .normal, .self_start, .self_end => unreachable,
    };
    const within: f32 = if (position.isOutOfFlow()) blk: {
        if (inset.start) |s| {
            if (inset.end) |e| break :blk if (direction.isRtl()) area_size - e - resolved_size - non_auto.end else s + non_auto.start;
            break :blk s + non_auto.start;
        }
        if (inset.end) |e| break :blk area_size - e - resolved_size - non_auto.end;
        break :blk aligned;
    } else aligned;
    return .{ .offset = grid_area.start + within, .margin = resolved };
}

fn relativeOffset(position: Position, inset: Line(?f32), direction: Direction) f32 {
    if (position != .relative) return 0;
    const neg_end: ?f32 = if (inset.end) |e| -e else null;
    const v = if (direction.isRtl()) (neg_end orelse inset.start) else (inset.start orelse neg_end);
    return v orelse 0;
}
