//! The known names: what a reader outside a template looks for by a fixed rule
//! (docs/SCRIPT_MODULE_DESIGN.md 3). The list is closed and the same on every target.

const std = @import("std");

pub const Role = enum {
    app,
    component,
    page,
    root_layout,
    /// A layout below the root layout.
    layout,

    /// The role in the words of a message or of `boink explain`.
    pub fn label(r: Role) []const u8 {
        return switch (r) {
            .app => "app template",
            .component => "component",
            .page => "page",
            .root_layout => "root layout",
            .layout => "layout",
        };
    }
};

pub const Names = struct {
    /// Record aliases that boink reads the fields of: they stay in the normal script.
    types: []const []const u8,
    /// Definitions that are public in either script.
    values: []const []const u8,
};

/// The one table. `view`, `ops` and `Prop_x` are not here: boink writes them.
pub const table = std.enums.EnumArray(Role, Names).init(.{
    .app = .{ .types = &.{"Model"}, .values = &.{"init!"} },
    .component = .{ .types = &.{ "Props", "Binds" }, .values = &.{} },
    .page = .{ .types = &.{"Model"}, .values = &.{ "init", "guard", "screen", "pages" } },
    .root_layout = .{ .types = &.{"Model"}, .values = &.{ "init", "guard", "tabs" } },
    .layout = .{ .types = &.{"Model"}, .values = &.{ "init", "guard" } },
});

/// `model` is the model type of the script: `Model`, or the name of `model="Name"`.
pub fn isType(role: Role, name: []const u8, model: []const u8) bool {
    for (table.get(role).types) |t| {
        const want = if (role != .component and std.mem.eql(u8, t, "Model")) model else t;
        if (std.mem.eql(u8, want, name)) return true;
    }
    return false;
}

pub fn isValue(role: Role, name: []const u8) bool {
    for (table.get(role).values) |v| if (std.mem.eql(u8, v, name)) return true;
    return false;
}

test "known names: the table of each role (SCRIPT_MODULE_DESIGN 3)" {
    const Row = struct { role: Role, values: []const []const u8, types: []const []const u8 };
    const rows = [_]Row{
        .{ .role = .app, .values = &.{"init!"}, .types = &.{"Model"} },
        .{ .role = .component, .values = &.{}, .types = &.{ "Props", "Binds" } },
        .{ .role = .page, .values = &.{ "init", "guard", "screen", "pages" }, .types = &.{"Model"} },
        .{ .role = .root_layout, .values = &.{ "init", "guard", "tabs" }, .types = &.{"Model"} },
        .{ .role = .layout, .values = &.{ "init", "guard" }, .types = &.{"Model"} },
    };
    const values = [_][]const u8{ "init!", "init", "guard", "screen", "tabs", "pages", "view", "ops", "start" };
    const types = [_][]const u8{ "Model", "Props", "Binds", "Todo" };
    for (rows) |row| {
        for (values) |n| try std.testing.expectEqual(has(row.values, n), isValue(row.role, n));
        for (types) |n| try std.testing.expectEqual(has(row.types, n), isType(row.role, n, "Model"));
    }
    // `model="State"` renames the model type, not the types of a component.
    try std.testing.expect(isType(.app, "State", "State"));
    try std.testing.expect(!isType(.app, "Model", "State"));
    try std.testing.expect(isType(.component, "Binds", "Binds"));
    try std.testing.expect(isType(.component, "Props", "Binds"));
    try std.testing.expectEqualStrings("app template", Role.app.label());
}

fn has(list: []const []const u8, name: []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, x, name)) return true;
    return false;
}
