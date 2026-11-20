//! A Zig port of Taffy (https://github.com/DioxusLabs/taffy, MIT): CSS block, flexbox and
//! absolute-positioning layout over a caller-provided node tree. See README.md.

const std = @import("std");

pub const geometry = @import("geometry.zig");
pub const style = @import("style.zig");
pub const tree = @import("tree.zig");
pub const cache = @import("cache.zig");
pub const compute = @import("compute.zig");
pub const math = @import("math.zig");
pub const taffy_tree = @import("taffy_tree.zig");

pub const Size = geometry.Size;
pub const Rect = geometry.Rect;
pub const Point = geometry.Point;
pub const Line = geometry.Line;

pub const Style = style.Style;
pub const Length = style.Length;
pub const Calc = style.Calc;
pub const AvailableSpace = style.AvailableSpace;
pub const Display = style.Display;
pub const Position = style.Position;
pub const FlexDirection = style.FlexDirection;
pub const FlexWrap = style.FlexWrap;
pub const AlignItems = style.AlignItems;
pub const AlignContent = style.AlignContent;

pub const NodeId = tree.NodeId;
pub const Layout = tree.Layout;
pub const LayoutInput = tree.LayoutInput;
pub const LayoutOutput = tree.LayoutOutput;
pub const Cache = cache.Cache;

pub const computeRootLayout = compute.computeRootLayout;
pub const computeChildLayoutDefault = compute.computeChildLayoutDefault;
pub const computeHiddenLayout = compute.computeHiddenLayout;
pub const computeLeafLayout = compute.leaf.computeLeafLayout;
pub const roundLayout = compute.roundLayout;

pub const TaffyTree = taffy_tree.TaffyTree;

pub const grid = compute.grid;
pub const DetailedGridInfo = grid.DetailedGridInfo;
pub const TrackSizingFunction = style.TrackSizingFunction;
pub const GridTemplateComponent = style.GridTemplateComponent;
pub const GridPlacement = style.GridPlacement;
pub const GridAutoFlow = style.GridAutoFlow;

test {
    std.testing.refAllDecls(@This());
    _ = compute.flexbox.balance;
    _ = taffy_tree;
}
