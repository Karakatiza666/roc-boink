//! The layout check of the staged `boink_engine.h` (experiments/skip-cross-compile PLAN.md A4):
//! the C header as translate-c reads it (module `c`) against the engine's `ops.zig` (module
//! `ops`). The Kotlin and Swift appliers read records by this header, so its record layout and
//! codes must be the engine's.
const std = @import("std");
const tt = std.testing;
const c = @import("c");
const ops = @import("ops");

test "boink_engine.h: boink_op is 48 bytes, align 8, with the fields of ops.Op at the same offsets" {
    try tt.expectEqual(@as(usize, 48), @sizeOf(c.boink_op));
    try tt.expectEqual(@as(usize, 8), @alignOf(c.boink_op));
    try tt.expectEqual(@as(usize, 40), @offsetOf(c.boink_op, "block"));
    const names = @typeInfo(ops.Op).@"struct".field_names;
    inline for (names) |f| {
        try tt.expectEqual(@sizeOf(@FieldType(ops.Op, f)), @sizeOf(@FieldType(c.boink_op, f)));
        try tt.expectEqual(@offsetOf(ops.Op, f), @offsetOf(c.boink_op, f));
    }
    try tt.expectEqual(names.len, @typeInfo(c.boink_op).@"struct".field_names.len);
}

test "boink_engine.h: the record, proto and attribute codes equal ops.zig's" {
    const pairs = .{
        .{ c.BOINK_OP_TEMPLATE, ops.TEMPLATE },            .{ c.BOINK_OP_PROTO, ops.PROTO },              .{ c.BOINK_OP_ATTRDEF, ops.ATTRDEF },
        .{ c.BOINK_OP_HANDLER, ops.HANDLER },              .{ c.BOINK_OP_SLOT, ops.SLOT },                .{ c.BOINK_OP_CLONE, ops.CLONE },
        .{ c.BOINK_OP_TEXT, ops.TEXT },                    .{ c.BOINK_OP_ATTR, ops.ATTR },                .{ c.BOINK_OP_PROP, ops.PROP },
        .{ c.BOINK_OP_BOOL, ops.BOOL },                    .{ c.BOINK_OP_STYLE, ops.STYLE },              .{ c.BOINK_OP_SUB, ops.SUB },
        .{ c.BOINK_OP_UNSUB, ops.UNSUB },                  .{ c.BOINK_OP_MOVE, ops.MOVE },                .{ c.BOINK_OP_REMOVE, ops.REMOVE },
        .{ c.BOINK_OP_INTRO, ops.INTRO },                  .{ c.BOINK_OP_LEAVE, ops.LEAVE },              .{ c.BOINK_OP_REVIVE, ops.REVIVE },
        .{ c.BOINK_OP_FLIP, ops.FLIP },                    .{ c.BOINK_OP_LAZY, ops.LAZY },                .{ c.BOINK_PROTO_ELEMENT, ops.PROTO_ELEMENT }, .{ c.BOINK_PROTO_TEXT, ops.PROTO_TEXT },
        .{ c.BOINK_PROTO_HOLE_TEXT, ops.PROTO_HOLE_TEXT }, .{ c.BOINK_PROTO_ANCHOR, ops.PROTO_ANCHOR },   .{ c.BOINK_PROTO_SUB, ops.PROTO_SUB },
        .{ c.BOINK_ATTR_STATIC, ops.ATTR_STATIC },         .{ c.BOINK_ATTR_ATTR, ops.ATTR_ATTR },         .{ c.BOINK_ATTR_PROP, ops.ATTR_PROP },
        .{ c.BOINK_ATTR_BOOL, ops.ATTR_BOOL },             .{ c.BOINK_ATTR_STYLE, ops.ATTR_STYLE },
    };
    inline for (pairs) |p| try tt.expectEqual(@as(u32, p[1]), @as(u32, @intCast(p[0])));
    // The effect records and the sentinels (adapter.zig, BOINK_NONE).
    try tt.expectEqual(@as(u32, 32), @as(u32, @intCast(c.BOINK_OP_TIMER)));
    try tt.expectEqual(@as(u32, 33), @as(u32, @intCast(c.BOINK_OP_TIMER_CANCEL)));
    try tt.expectEqual(@as(u32, 0xFFFF_FFFF), @as(u32, c.BOINK_NONE));
}
