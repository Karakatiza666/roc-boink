//! The op buffer of the Blitz engine (docs/gpu/blitz-design.md 2.4): the native
//! twin of the web's `platforms/web/host/ops.zig`. The engine writes one
//! record per op; the Rust host reads them after the engine call returned
//! (`boink_engine_ops`, `boink_engine_arena`), applies them, then clears the buffer
//! (`boink_engine_ops_clear`). Zig never calls Rust to touch the DOM.
//!
//! A record is fixed size (`Op`, an `extern struct` that the Rust side mirrors). Its
//! strings (names, values, the template HTML) are copied into one byte arena and
//! given as offset and length, so a record stays valid when the arena grows and
//! the host needs no knowledge of engine lifetimes. Same op codes as the web:
//!
//!   TEMPLATE a=template, b=n refs, s1=html, s2=refs (u32 words, little endian:
//!            per ref the path length, then the steps)
//!   CLONE    a=template, b=base handle, c=before handle (NONE: the end of the root)
//!   TEXT     a=handle, s2=value
//!   ATTR     a=handle, s1=name, s2=value       PROP the same
//!   BOOL     a=handle, s1=name, b=0/1
//! A block handle is 64 bits (the slot index in the low 32 bits, its generation above):
//! a record that names a block has it in `block` (ON, SUB, UNSUB, LEAVE, LAZY), else 0.
//!
//!   ON       a=handle, s1=event, block=block handle, c=handler word: the handler index, bit 30
//!            `|prevent`, bit 31 `|stop` (JF4), bits 29 to 26 `|capture`, samples, `|lock` and
//!            `|outside` (compile.zig `Handler.wire`)
//!   MOVE     a=first, b=last, c=before         REMOVE a=first, b=last
//!   SUB      block=block handle, b=sub index, s1=kind, s2=arg
//!   UNSUB    block=block handle, b=sub index
//!   INTRO    a=first, b=last, c=base handle (docs/ANIMATION_DESIGN.md 4.3, 8.3: a block
//!            that a refresh mounted plays its intro)
//!   LEAVE    block=block handle, b=first, c=last, d=base handle (4.2: a removed block with an
//!            outro; the host calls `boink_engine_left(block)` when the outro ended)
//!   REVIVE   a=first, b=last, c=base handle (4.4, 8.4: a leaving block came back; the
//!            host cancels its leave and reverses it to the enter phase)
//!   FLIP     a=anchor (4.5, 8.6: an each with `animate` is about to insert, remove or move
//!            items; the host records the places of the marked items before the anchor and
//!            plays their moves after the batch)
//!   LAZY     block=block handle; s1=eleven words (u32, little endian): slot, anchor, len, start,
//!            end, pin, shift, range sub, initial, overscan, stripe; s2=the first node of each kid
//!            (WN4: a lazy each refreshed; the host sizes its spacers and asks the engine for its
//!            places, `boink_engine_lazy_range`, `_pin` and `_find`)
//!   HOLE     a=handle, s1=name (a mount skipped the write of a false boolean hole: no DOM
//!            write, the host learns that the element has the hole and that the model's
//!            value is false, so it can show that value after a refused edit)
const std = @import("std");

pub const TEMPLATE: u32 = 1;
pub const CLONE: u32 = 2;
pub const TEXT: u32 = 3;
pub const ATTR: u32 = 4;
pub const PROP: u32 = 5;
pub const BOOL: u32 = 6;
pub const ON: u32 = 7;
pub const MOVE: u32 = 8;
pub const REMOVE: u32 = 9;
pub const SUB: u32 = 10;
pub const UNSUB: u32 = 11;
pub const INTRO: u32 = 12;
pub const LEAVE: u32 = 13;
pub const REVIVE: u32 = 14;
pub const FLIP: u32 = 15;
pub const HOLE: u32 = 16;
pub const LAZY: u32 = 17;

/// One op. 48 bytes, align 8; `host/src/engine.rs` has the same layout.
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
    /// The block handle (ON, SUB, UNSUB, LEAVE, LAZY), else 0.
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
        const off = b.arena.items.len;
        if (off + v.len > std.math.maxInt(u32)) return error.OutOfMemory;
        try b.arena.appendSlice(gpa, v);
        return .{ .off = @intCast(off), .len = @intCast(v.len) };
    }

    pub fn words(b: *Buf, gpa: std.mem.Allocator, v: []const u32) error{OutOfMemory}!Str {
        const off = b.arena.items.len;
        for (v) |w| {
            var le: [4]u8 = undefined;
            std.mem.writeInt(u32, &le, w, .little);
            try b.arena.appendSlice(gpa, &le);
        }
        return .{ .off = @intCast(off), .len = @intCast(b.arena.items.len - off) };
    }

    /// An op with up to four numbers and two strings.
    pub fn push(b: *Buf, gpa: std.mem.Allocator, code: u32, n: [4]u32, block: u64, s1: Str, s2: Str) error{OutOfMemory}!void {
        try b.ops.append(gpa, .{ .code = code, .a = n[0], .b = n[1], .c = n[2], .d = n[3], .s1_off = s1.off, .s1_len = s1.len, .s2_off = s2.off, .s2_len = s2.len, .block = block });
    }

    /// DOM ops in the buffer (TEMPLATE, SUB and UNSUB are not DOM ops).
    pub fn domOps(b: *const Buf) usize {
        var n: usize = 0;
        for (b.ops.items) |o| {
            if (o.code != TEMPLATE and o.code < SUB) n += 1;
        }
        return n;
    }

    pub fn slice(b: *const Buf, off: u32, len: u32) []const u8 {
        return b.arena.items[off..][0..len];
    }
};

test "op records and the arena" {
    const gpa = std.testing.allocator;
    var b: Buf = .{};
    defer b.deinit(gpa);
    const html = try b.str(gpa, "<div><!----></div>");
    const refs = try b.words(gpa, &.{ 1, 0, 2, 0, 0 });
    try b.push(gpa, TEMPLATE, .{ 0, 2, 0, 0 }, 0, html, refs);
    try b.push(gpa, CLONE, .{ 0, 0, 0xFFFF_FFFF, 0 }, 0, .{}, .{});
    const name = try b.str(gpa, "class");
    const value = try b.str(gpa, "big");
    try b.push(gpa, ATTR, .{ 1, 0, 0, 0 }, 0, name, value);
    try std.testing.expectEqual(@as(usize, 3), b.ops.items.len);
    try std.testing.expectEqual(@as(usize, 2), b.domOps());
    const t = b.ops.items[0];
    try std.testing.expectEqualStrings("<div><!----></div>", b.slice(t.s1_off, t.s1_len));
    try std.testing.expectEqual(@as(u32, 20), t.s2_len);
    try std.testing.expectEqualSlices(u8, &.{ 2, 0, 0, 0 }, b.slice(t.s2_off + 8, 4));
    const a = b.ops.items[2];
    try std.testing.expectEqualStrings("class", b.slice(a.s1_off, a.s1_len));
    try std.testing.expectEqualStrings("big", b.slice(a.s2_off, a.s2_len));
    b.clear();
    try std.testing.expectEqual(@as(usize, 0), b.ops.items.len);
    try std.testing.expectEqual(@as(usize, 0), b.arena.items.len);
}
