//! The texts between `<code_editor>` and Roc (packages/dvui/EditorWire.roc), and the arithmetic of
//! an edit. No DVUI, so
//! the headless specs send the same edits as the walk.
//!
//! | Text | Form |
//! |---|---|
//! | an edit | `AT REMOVED_LEN\n`, the removed bytes, the added bytes |
//! | a selection | `ANCHOR CARET` |
//! | spans | per span: the gap from the end of the one before, its length, its look: numbers (`Digits`) |
//! | marks | per mark: `START END KIND MESSAGE_LEN\n`, then the message |

const std = @import("std");

/// `added` in place of `removed` at byte `at`.
pub const Change = struct { at: usize, removed: []const u8, added: []const u8 };

fn inside(s: []const u8, i: usize) bool {
    return i < s.len and s[i] & 0xC0 == 0x80;
}

/// The change from `old` to `new`, both UTF-8, in whole characters. `caret` is the end of the
/// selection in `new`: of several equal changes (one more `a` in `aaa`) it gives the one before the caret.
pub fn diff(old: []const u8, new: []const u8, caret: usize) Change {
    const shorter = @min(old.len, new.len);
    var tail: usize = 0;
    const tail_max = @min(shorter, new.len - @min(caret, new.len));
    while (tail < tail_max and old[old.len - 1 - tail] == new[new.len - 1 - tail]) tail += 1;
    while (tail > 0 and (inside(old, old.len - tail) or inside(new, new.len - tail))) tail -= 1;
    var head: usize = 0;
    while (head < shorter - tail and old[head] == new[head]) head += 1;
    while (head > 0 and (inside(old, head) or inside(new, head))) head -= 1;
    return .{ .at = head, .removed = old[head .. old.len - tail], .added = new[head .. new.len - tail] };
}

pub fn editText(a: std.mem.Allocator, c: Change) std.mem.Allocator.Error![]u8 {
    return std.fmt.allocPrint(a, "{d} {d}\n{s}{s}", .{ c.at, c.removed.len, c.removed, c.added });
}

/// Where the offset `at` of the text before a change is after it. An offset in the removed
/// bytes moves to the nearest byte that is left.
pub fn moved(at: usize, change_at: usize, removed_len: usize, added_len: usize) usize {
    if (at <= change_at) return at;
    if (at >= change_at + removed_len) return at - removed_len + added_len;
    return @min(at, change_at + added_len);
}

/// `at` moved down to the start of its character, or to the end of the text.
pub fn floorChar(text: []const u8, at: usize) usize {
    var i = @min(at, text.len);
    while (inside(text, i)) i -= 1;
    return i;
}

pub const Look = enum(u8) {
    keyword,
    type,
    function,
    string,
    number,
    comment,
    operator,
    constant,
    /// The colour follows as one more number.
    rgb,
};

pub const Span = struct { start: usize, end: usize, look: Look, rgb: u24 = 0 };

/// Numbers in base 32, the low digit first: the byte `'0' + digit`, plus 32 when more digits follow.
const Digits = struct {
    text: []const u8,
    i: usize = 0,

    fn next(d: *Digits) ?u32 {
        var n: u64 = 0;
        var shift: u6 = 0;
        while (d.i < d.text.len and shift < 35) : (shift += 5) {
            const c = d.text[d.i] -% '0';
            d.i += 1;
            if (c >= 64) return null;
            n |= @as(u64, c & 31) << shift;
            if (c < 32) return std.math.cast(u32, n);
        }
        return null;
    }
};

/// The spans of `text`, appended to `out`. False: the text has another form.
pub fn spans(gpa: std.mem.Allocator, text: []const u8, out: *std.ArrayList(Span)) std.mem.Allocator.Error!bool {
    var d = Digits{ .text = text };
    var at: usize = 0;
    while (d.i < text.len) {
        const start = at + (d.next() orelse return false);
        const end = start + (d.next() orelse return false);
        const look = std.enums.fromInt(Look, d.next() orelse return false) orelse return false;
        const rgb: u24 = if (look == .rgb) @truncate(d.next() orelse return false) else 0;
        try out.append(gpa, .{ .start = start, .end = end, .look = look, .rgb = rgb });
        at = end;
    }
    return true;
}

pub const MarkKind = enum(u8) { @"error", warning, info };
/// `message` is a part of the text that `marks` read.
pub const Mark = struct { start: usize, end: usize, kind: MarkKind, message: []const u8 };

pub fn marks(gpa: std.mem.Allocator, text: []const u8, out: *std.ArrayList(Mark)) std.mem.Allocator.Error!bool {
    var rest = text;
    while (rest.len > 0) {
        const eol = std.mem.indexOfScalar(u8, rest, '\n') orelse return false;
        var words = std.mem.splitScalar(u8, rest[0..eol], ' ');
        var n: [4]usize = undefined;
        for (&n) |*x| x.* = std.fmt.parseInt(usize, words.next() orelse return false, 10) catch return false;
        const kind = std.enums.fromInt(MarkKind, n[2]) orelse return false;
        rest = rest[eol + 1 ..];
        if (n[3] > rest.len) return false;
        try out.append(gpa, .{ .start = n[0], .end = @max(n[0], n[1]), .kind = kind, .message = rest[0..n[3]] });
        rest = rest[n[3]..];
    }
    return true;
}

pub const Selection = struct { anchor: usize, caret: usize };

pub fn selection(text: []const u8) ?Selection {
    const sp = std.mem.indexOfScalar(u8, text, ' ') orelse return null;
    return .{
        .anchor = std.fmt.parseInt(usize, text[0..sp], 10) catch return null,
        .caret = std.fmt.parseInt(usize, text[sp + 1 ..], 10) catch return null,
    };
}

const t = std.testing;

fn expectChange(old: []const u8, new: []const u8, caret: usize, at: usize, removed: []const u8, added: []const u8) !void {
    const c = diff(old, new, caret);
    try t.expectEqual(at, c.at);
    try t.expectEqualStrings(removed, c.removed);
    try t.expectEqualStrings(added, c.added);
}

test "diff: whole characters, and the change at the caret" {
    try expectChange("aaa", "aaaa", 1, 0, "", "a");
    try expectChange("aaa", "aaaa", 4, 3, "", "a");
    try expectChange("aaa", "aa", 1, 1, "a", "");
    // E9 and E8 share the first byte, E9 and U+0129 the last one.
    try expectChange("x\u{e9}y", "x\u{e8}y", 3, 1, "\u{e9}", "\u{e8}");
    try expectChange("x\u{e9}y", "x\u{129}y", 3, 1, "\u{e9}", "\u{129}");
    try expectChange("\u{1F600}", "\u{1F601}", 4, 0, "\u{1F600}", "\u{1F601}");
    try expectChange("", "a\r\n", 3, 0, "", "a\r\n");
    // No change: empty, at the caret.
    try expectChange("same", "same", 2, 2, "", "");
}

test "moved: before, in and after the removed bytes" {
    try t.expectEqual(3, moved(3, 3, 0, 1));
    try t.expectEqual(5, moved(4, 3, 0, 1));
    try t.expectEqual(3, moved(5, 3, 4, 0));
    try t.expectEqual(4, moved(5, 3, 4, 1));
    try t.expectEqual(3, moved(7, 3, 4, 0));
}

test "floorChar" {
    try t.expectEqual(1, floorChar("a\u{1F600}b", 4));
    try t.expectEqual(5, floorChar("a\u{1F600}b", 5));
    try t.expectEqual(6, floorChar("a\u{1F600}b", 99));
}

test "spans and marks: what Dvui.roc writes, and other texts" {
    var s: std.ArrayList(Span) = .empty;
    defer s.deinit(t.allocator);
    // The same text is in a test of EditorWire.roc.
    try t.expect(try spans(t.allocator, "020X1T35018oooo?", &s));
    try t.expectEqualSlices(Span, &.{
        .{ .start = 0, .end = 2, .look = .keyword },
        .{ .start = 42, .end = 142, .look = .comment },
        .{ .start = 142, .end = 143, .look = .rgb, .rgb = 0xFFFFFF },
    }, s.items);
    try t.expect(!try spans(t.allocator, "02", &s));
    try t.expect(!try spans(t.allocator, "02:", &s));
    var m: std.ArrayList(Mark) = .empty;
    defer m.deinit(t.allocator);
    try t.expect(try marks(t.allocator, "3 5 0 7\ntwo\nlin1 0 2 0\n", &m));
    try t.expectEqual(2, m.items.len);
    try t.expectEqualStrings("two\nlin", m.items[0].message);
    try t.expectEqual(1, m.items[1].end);
    try t.expect(!try marks(t.allocator, "3 5 0 7\ntwo", &m));
    try t.expect(!try marks(t.allocator, "3 5 9 0\n", &m));
}
