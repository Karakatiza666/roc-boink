//! The op buffer of the macOS engine adapter (docs/TEMPLATE_TARGETS.md 3.5, T13): the
//! records that the Swift backend (T14, `Applier.swift`) reads after an engine call
//! returned (`boink_engine_ops`, `boink_engine_arena`), applies, then clears
//! (`boink_engine_ops_clear`). The engine never calls Swift per op. `boink_engine.h`
//! has the same layout and the same codes; the C header is the contract for Swift.
//!
//! A record is fixed size (`Op`, 48 bytes, align 8). Its strings are copied into one
//! byte arena and given as offset and length, so a record stays valid when the arena
//! grows. Node handles: 0 is the root container; a block's nodes are `base + proto
//! index` (`.tree` output, hostlib/engine/compile.zig). NONE is 0xFFFFFFFF.
//!
//! A block handle (the engine's `Handle`: the block index in the low 32 bits, its generation
//! in the next 21) is the u64 field `block` of the records that name a block: CLONE, SUB,
//! UNSUB, LEAVE, REVIVE and LAZY. Every other record has `block` 0. The entries that take a
//! block handle take it as a u64 (BL1).
//!
//!   TEMPLATE a=template, b=n protos, c=n handlers, d=n slots. Then, in this order:
//!            b PROTO records (each one followed by its c ATTRDEF records), c HANDLER
//!            records, d SLOT records. Sent once, before the first CLONE of the template.
//!   PROTO    a=kind (PROTO_ELEMENT, PROTO_TEXT, PROTO_HOLE_TEXT, PROTO_ANCHOR, PROTO_SUB),
//!            b=parent proto (NONE: top level), c=n attributes, s1=tag or static text or
//!            subscription kind, s2=subscription argument
//!   ATTRDEF  a=code (ATTR_STATIC, ATTR_ATTR, ATTR_PROP, ATTR_BOOL, ATTR_STYLE),
//!            b=attribute index in the proto, s1=name, s2=static value
//!   HANDLER  a=proto (the node of the handler), b=handler index, c=mode bits, s1=event
//!   SLOT     a=anchor proto, b=slot kind (SLOT_*), c=child template (an item or part;
//!            a switch's branches are templates of their own), d=1 for a list (C2)
//!   CLONE    a=template, b=base handle, c=before handle (NONE: the end of the root),
//!            block=block handle (C5: the handlers of the block are the template's HANDLER
//!            records on nodes base + proto; there is no ON record)
//!   TEXT     a=node, s2=value
//!   ATTR     a=node, b=attribute index, s1=name, s2=value   PROP, STYLE the same
//!   BOOL     a=node, b=attribute index, c=0 or 1, s1=name
//!   SUB      a=node, block=block handle, c=subscription index, s1=kind, s2=argument
//!   UNSUB    block=block handle, c=subscription index
//!   MOVE     a=first, b=last, c=before                     REMOVE a=first, b=last
//!
//! Animation records (T18a, docs/ANIMATION_DESIGN.md 4.6; the engine's hooks `intro`,
//! `leave`, `revive`, `flip`). The spec text rides in the `data-boink-t`, `-in`, `-out` and
//! `-animate` attributes (ATTRDEF static value, or an ATTR record for a hole). `d` of
//! INTRO, LEAVE and REVIVE is the block's base handle (the template is that of its CLONE).
//!   INTRO    a=first, b=last, d=base: a block mounted by a refresh plays its intros
//!   LEAVE    block=block handle, b=first, c=last, d=base: the block was removed and has an
//!            outro. Its nodes stay (no REMOVE) until the host calls `boink_engine_left(block)`;
//!            that call then makes the REMOVE of b..c. With no outro to play, call it at once.
//!   REVIVE   a=first, b=last, block=block handle, d=base: leaving block `block` is mounted again
//!            (its nodes are in place; a MOVE may come before it): its outro turns into the
//!            intro from where it is. A later `left` for it does nothing.
//!   FLIP     a=anchor handle: a keyed each with `animate` will insert, remove or move items
//!            in this batch; keep the places of the marked items before the anchor now, and
//!            play the moves after the batch's layout
//!
//! C2 (a list row as a handle range): a row is a CLONE of the child template of a SLOT
//! with d=1. Its nodes are the handles b .. b + n protos - 1 of that template; its
//! nested parts (a `show` or `switch` inside the row) are CLONEs of their own, before an
//! anchor inside the range. A MOVE or REMOVE of a row gives its first and last top-level
//! node, both in the range.
//!
//! WN (a lazy list, `Mac.each_lazy`, `{#each ... lazy}`): the `list` has the mounted rows only,
//! the rows at places `[start, end)` of the list and at most one pinned row. After each refresh
//! of the slot, one record:
//!   LAZY     block=block handle, b=slot index (of the block's template), c=anchor node (its parent
//!            is the `list`), d=len (the table's row count); s1="START END PIN SHIFT RANGE
//!            INITIAL OVERSCAN STRIPE": the mounted places (clamped to len), PIN the pinned place
//!            (NONE: none), SHIFT how many places the first row in view moved in this write (a
//!            signed number), RANGE the index of the range handler's SUB record (NONE: none),
//!            then the options. The host calls `boink_engine_lazy_range`, `_pin` and `_find`.
const std = @import("std");

pub const TEMPLATE: u32 = 1;
pub const PROTO: u32 = 2;
pub const ATTRDEF: u32 = 3;
pub const HANDLER: u32 = 4;
pub const SLOT: u32 = 5;
pub const CLONE: u32 = 6;
pub const TEXT: u32 = 7;
pub const ATTR: u32 = 8;
pub const PROP: u32 = 9;
pub const BOOL: u32 = 10;
pub const STYLE: u32 = 11;
pub const SUB: u32 = 12;
pub const UNSUB: u32 = 13;
pub const MOVE: u32 = 14;
pub const REMOVE: u32 = 15;
pub const INTRO: u32 = 16;
pub const LEAVE: u32 = 17;
pub const REVIVE: u32 = 18;
pub const FLIP: u32 = 19;
/// The lazy each's record (WN, `View.EachBy` kind 3), after each refresh of a lazy slot.
pub const LAZY: u32 = 20;
/// The highest view or animation code (a reader's table size is LAST + 1; the effect
/// records TIMER and TIMER_CANCEL, 32 and 33, are in `adapter.zig`).
pub const LAST: u32 = LAZY;

/// PROTO kinds: `compile.ProtoKind` in order.
pub const PROTO_ELEMENT: u32 = 0;
pub const PROTO_TEXT: u32 = 1;
pub const PROTO_HOLE_TEXT: u32 = 2;
pub const PROTO_ANCHOR: u32 = 3;
pub const PROTO_SUB: u32 = 4;

/// ATTRDEF codes: the op codes of Template.roc (`compile.STATIC` and on).
pub const ATTR_STATIC: u32 = 10;
pub const ATTR_ATTR: u32 = 11;
pub const ATTR_PROP: u32 = 12;
pub const ATTR_BOOL: u32 = 13;
pub const ATTR_STYLE: u32 = 14;

/// One op. 48 bytes, align 8; `boink_engine.h` has the same layout.
pub const Op = extern struct {
    code: u32,
    a: u32 = 0,
    b: u32 = 0,
    c: u32 = 0,
    d: u32 = 0,
    s1_off: u32 = 0,
    s1_len: u32 = 0,
    s2_off: u32 = 0,
    s2_len: u32 = 0,
    pad: u32 = 0,
    /// The block handle of CLONE, SUB, UNSUB, LEAVE, REVIVE and LAZY; 0 in the others.
    block: u64 = 0,
};

comptime {
    if (@sizeOf(Op) != 48 or @alignOf(Op) != 8 or @offsetOf(Op, "block") != 40) @compileError("Op layout");
}

/// A string in the arena.
pub const Str = struct { off: u32 = 0, len: u32 = 0 };

pub const Buf = struct {
    ops: std.ArrayList(Op) = .empty,
    arena: std.ArrayList(u8) = .empty,

    pub fn clear(b: *Buf) void {
        b.ops.clearRetainingCapacity();
        b.arena.clearRetainingCapacity();
    }

    pub fn deinit(b: *Buf, gpa: std.mem.Allocator) void {
        b.ops.deinit(gpa);
        b.arena.deinit(gpa);
        b.* = .{};
    }

    pub fn str(b: *Buf, gpa: std.mem.Allocator, v: []const u8) error{OutOfMemory}!Str {
        if (v.len == 0) return .{};
        const off = b.arena.items.len;
        if (off + v.len > std.math.maxInt(u32)) return error.OutOfMemory;
        try b.arena.appendSlice(gpa, v);
        return .{ .off = @intCast(off), .len = @intCast(v.len) };
    }

    /// An op with up to four numbers, a block handle (0: none) and two strings. Returns its index.
    pub fn push(b: *Buf, gpa: std.mem.Allocator, code: u32, n: [4]u32, block: u64, s1: Str, s2: Str) error{OutOfMemory}!usize {
        try b.ops.append(gpa, .{ .code = code, .a = n[0], .b = n[1], .c = n[2], .d = n[3], .s1_off = s1.off, .s1_len = s1.len, .s2_off = s2.off, .s2_len = s2.len, .block = block });
        return b.ops.items.len - 1;
    }

    pub fn slice(b: *const Buf, off: u32, len: u32) []const u8 {
        return b.arena.items[off..][0..len];
    }
};

test "op records and the arena" {
    const gpa = std.testing.allocator;
    var b: Buf = .{};
    defer b.deinit(gpa);
    _ = try b.push(gpa, TEMPLATE, .{ 0, 1, 0, 0 }, 0, .{}, .{});
    _ = try b.push(gpa, PROTO, .{ PROTO_ELEMENT, 0xFFFF_FFFF, 1, 0 }, 0, try b.str(gpa, "button"), .{});
    _ = try b.push(gpa, ATTRDEF, .{ ATTR_STATIC, 0, 0, 0 }, 0, try b.str(gpa, "title"), try b.str(gpa, "Add"));
    const k = try b.push(gpa, CLONE, .{ 0, 1, 0xFFFF_FFFF, 0 }, 3 << 32 | 7, .{}, .{});
    try std.testing.expectEqual(@as(usize, 3), k);
    try std.testing.expectEqual(@as(u64, 3 << 32 | 7), b.ops.items[3].block);
    const a = b.ops.items[2];
    try std.testing.expectEqualStrings("title", b.slice(a.s1_off, a.s1_len));
    try std.testing.expectEqualStrings("Add", b.slice(a.s2_off, a.s2_len));
    b.clear();
    try std.testing.expectEqual(@as(usize, 0), b.ops.items.len);
}
