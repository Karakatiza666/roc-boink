//! The shape of a generated fixture (see gen_fixtures.py).
const taffy = @import("taffy");

pub const Node = struct {
    /// Index of the parent in `Fixture.nodes` (pre-order), null for the root.
    parent: ?usize,
    style: taffy.Style,
    /// Byte lengths of the Ahem text's zero-width-space separated segments; null when the
    /// node has no text content (a container, or an empty leaf).
    text: ?[]const u16,
    vertical: bool = false,
    /// Expected x, y, width, height.
    expect: [4]f32,
    /// Expected scroll width and height, when the fixture records them.
    scroll: ?[2]f32,
};

pub const Fixture = struct {
    name: []const u8,
    rounding: bool,
    viewport: taffy.Size(taffy.AvailableSpace),
    nodes: []const Node,
};
