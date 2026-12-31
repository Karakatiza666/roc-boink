//! A warning for a wrong value of roc with `--opt=speed` and `--opt=size --specialize=yes`
//! (nightly-2026-12-24 to 12-30): in a `while` loop, a list that a name still holds can change when a
//! call makes the next value of the variable that the list came from.
//!
//!     while $n < 2 {
//!         old = $bag.items
//!         $bag = $bag.fill()
//!         show!(old)              the items after `fill`
//!     }
//!
//! `boink dev` and `boink test` are right, so an author sees it only in the release build. This is a
//! search in the text: it knows no types. scripts/roc-hazards.py has the same rule for this repository.

const std = @import("std");
const lexm = @import("lex.zig");

const Tok = lexm.Tok;

pub const Held = struct {
    name: []const u8,
    /// With its `$`.
    variable: []const u8,
    line: u32,
    /// From 1, in bytes, as in a report of roc.
    column: u32,
};

/// The names of `src` that hold a list over such a call, in source order. `src`: Roc code. None for a text
/// that the lexer does not take: roc tells its error.
pub fn find(a: std.mem.Allocator, src: []const u8) ![]const Held {
    var err_pos: u32 = 0;
    const toks = lexm.lexAll(a, src, 0, src.len, &err_pos) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return &.{},
    };
    const t: Text = try .init(a, src, toks);
    var found: std.ArrayList(Held) = .empty;
    for (toks, 0..) |tok, at| {
        if (tok.kind != .lower or !t.is(at, "while")) continue;
        const open = t.bodyOf(at) orelse continue;
        const end = lexm.matching(toks, open) orelse continue;
        var i = open + 1;
        while (i + 1 < end) : (i += 1) {
            if (toks[i].kind != .lower or toks[i + 1].kind != .eq or !toks[i].nl_before) continue;
            if (t.word(i)[0] == '$' or lexm.isKeyword(t.word(i))) continue;
            // An inner loop is in the body of the outer one too.
            for (found.items) |f| {
                if (f.line == t.lines[i]) break;
            } else if (try t.heldAt(i, end)) |held| try found.append(a, held);
        }
    }
    return found.items;
}

const Text = struct {
    src: []const u8,
    toks: []const Tok,
    lines: []const u32,
    columns: []const u32,

    fn init(a: std.mem.Allocator, src: []const u8, toks: []const Tok) !Text {
        const lines = try a.alloc(u32, toks.len);
        const columns = try a.alloc(u32, toks.len);
        var line: u32 = 1;
        var line_start: usize = 0;
        var p: usize = 0;
        for (toks, lines, columns) |tok, *l, *c| {
            while (p < tok.start) : (p += 1) if (src[p] == '\n') {
                line += 1;
                line_start = p + 1;
            };
            l.* = line;
            c.* = @intCast(tok.start - line_start);
        }
        return .{ .src = src, .toks = toks, .lines = lines, .columns = columns };
    }

    fn word(t: Text, i: usize) []const u8 {
        return t.src[t.toks[i].start..t.toks[i].end];
    }

    fn is(t: Text, i: usize, text: []const u8) bool {
        return std.mem.eql(u8, t.word(i), text);
    }

    fn kind(t: Text, i: usize) ?lexm.Kind {
        return if (i < t.toks.len) t.toks[i].kind else null;
    }

    /// The `{` of the body of the `while` at `at`. The body opens a new line, a record in the condition does not.
    fn bodyOf(t: Text, at: usize) ?usize {
        var i = at + 1;
        while (i + 1 < t.toks.len) : (i += 1) {
            if (t.toks[i].kind == .lbrace and t.toks[i + 1].nl_before) return i;
            if (isOpener(t.toks[i].kind)) i = lexm.matching(t.toks, i) orelse return null;
            if (isCloser(t.toks[i + 1].kind)) return null;
        }
        return null;
    }

    /// The name bound at `i`, when it holds a part of a variable over a call that makes the next one.
    fn heldAt(t: Text, i: usize, end: usize) !?Held {
        // The binding goes on in lines that are further in, or that close a bracket.
        var stop = i + 2;
        while (stop < end and !(t.toks[stop].nl_before and t.columns[stop] <= t.columns[i] and !isCloser(t.toks[stop].kind))) stop += 1;
        if (t.isNumber(i, stop, end)) return null;
        var j = i + 2;
        var calls: u32 = 0;
        var openers: [64]bool = undefined;
        var depth: usize = 0;
        while (j < stop) : (j += 1) {
            const k = t.toks[j].kind;
            if (isOpener(k)) {
                if (depth == openers.len) return null;
                // The arguments of a call, or `${..}`. A tag keeps what it gets.
                openers[depth] = k == .lparen and (t.toks[j].virtual or t.toks[j - 1].kind == .lower or t.toks[j - 1].kind == .rparen);
                calls += @intFromBool(openers[depth]);
                depth += 1;
            } else if (isCloser(k)) {
                if (depth == 0) return null;
                depth -= 1;
                calls -= @intFromBool(openers[depth]);
            } else if (k == .lower and t.word(j)[0] == '$' and calls == 0) {
                const after = t.pathEnd(j);
                const keeps = switch (t.toks[j - 1].kind) {
                    .eq, .lparen, .lbrack, .lbrace, .comma, .colon, .dotdot => after == stop or isCloser(t.toks[after].kind) or t.toks[after].kind == .comma,
                    else => false,
                };
                if (!keeps) continue;
                const call = t.nextValue(j, after, stop, end) orelse continue;
                for (call..end) |u| {
                    if (t.isRead(i, u)) return .{ .name = t.word(i), .variable = t.word(j), .line = t.lines[i], .column = t.columns[i] + 1 };
                }
            }
        }
        return null;
    }

    /// The end of `$x.a.b` at `i`. The name of a method is no part of it.
    fn pathEnd(t: Text, i: usize) usize {
        var j = i + 1;
        while (t.kind(j) == .dot and (t.kind(j + 1) == .lower or t.kind(j + 1) == .num) and t.kind(j + 2) != .lparen) j += 2;
        return j;
    }

    /// Where the variable of the path `from..after` gets a value that a call makes of the path, or of a value
    /// that holds it.
    fn nextValue(t: Text, from: usize, after: usize, start: usize, end: usize) ?usize {
        var i = start;
        next: while (i + 1 < end) : (i += 1) {
            if (!t.toks[i].nl_before or t.toks[i + 1].kind != .eq or !t.is(i, t.word(from))) continue;
            var parens: usize = 0;
            var j = i + 2;
            while (j < end) : (j += 1) {
                if (t.toks[j].nl_before and t.columns[j] <= t.columns[i] and !isCloser(t.toks[j].kind)) continue :next;
                if (t.is(j, t.word(from))) {
                    const given = t.pathEnd(j);
                    const is_method = t.kind(given) == .dot and given + 1 < end and !isOfNumbers(t.word(given + 1));
                    const is_argument = parens > 0 and (t.toks[j - 1].kind == .lparen or t.toks[j - 1].kind == .comma);
                    if ((is_method or is_argument) and t.isPartOf(from, after, j, given)) return i;
                }
                if (t.toks[j].kind == .lparen) parens += 1;
                if (t.toks[j].kind == .rparen) parens -|= 1;
            }
        }
        return null;
    }

    /// Whether the path `from..after` begins with the path `j..given`.
    fn isPartOf(t: Text, from: usize, after: usize, j: usize, given: usize) bool {
        if (given - j > after - from) return false;
        for (0..given - j) |k| if (!t.is(from + k, t.word(j + k))) return false;
        return true;
    }

    /// Whether the token `u` reads the name at `i` as a value: not in a sum or a test, and no field.
    fn isRead(t: Text, i: usize, u: usize) bool {
        if (!t.is(u, t.word(i)) or t.kind(u) != .lower) return false;
        const after = t.kind(u + 1) orelse return false;
        if (t.toks[u - 1].kind == .dot) return false;
        if (after == .dot) return true;
        const is_first = switch (t.toks[u - 1].kind) {
            .lparen, .lbrack, .comma, .colon, .eq => true,
            .lower => t.is(u - 1, "match") or t.is(u - 1, "in"),
            else => false,
        };
        return is_first and (isCloser(after) or after == .comma or after == .lbrace);
    }

    /// Whether the name at `i` stands in a sum or beside a `<`.
    fn isNumber(t: Text, i: usize, stop: usize, end: usize) bool {
        for (stop..end) |u| {
            if (t.is(u, t.word(i)) and (isSign(t.word(u - 1)) or (u + 1 < end and isSign(t.word(u + 1))))) return true;
        }
        return false;
    }
};

fn isSign(word: []const u8) bool {
    for ([_][]const u8{ "+", "-", "*", "/", "//", "%", "<", ">", "<=", ">=" }) |s| if (std.mem.eql(u8, s, word)) return true;
    return false;
}

/// A method of numbers, which hold no list.
fn isOfNumbers(word: []const u8) bool {
    if (std.mem.startsWith(u8, word, "to_") and word.len > 4) return std.mem.indexOfScalar(u8, "iuf", word[3]) != null and std.ascii.isDigit(word[4]);
    const first = word[0 .. std.mem.indexOfScalar(u8, word, '_') orelse word.len];
    for ([_][]const u8{ "plus", "minus", "times", "div", "rem", "mod", "bitwise", "shl", "shr", "abs", "min", "max" }) |m| if (std.mem.eql(u8, m, first)) return true;
    return false;
}

fn isOpener(k: lexm.Kind) bool {
    return k == .lparen or k == .lbrack or k == .lbrace;
}

fn isCloser(k: lexm.Kind) bool {
    return k == .rparen or k == .rbrack or k == .rbrace;
}

pub const title = "A LIST CHANGES UNDER ITS NAME";

/// The report for the names of the file `src`, in the form of roc's reports, which `translate` of main.zig
/// maps to a template.
pub fn report(a: std.mem.Allocator, out: *std.ArrayList(u8), file: []const u8, src: []const u8, found: []const Held) !void {
    for (found) |h| {
        // The model of a handler: a name that boink wrote.
        const variable = if (std.mem.startsWith(u8, h.variable, "$boink_")) "the model" else try std.fmt.allocPrint(a, "`{s}`", .{h.variable});
        try out.print(a, "\u{2500}\u{2500} \u{25cb} " ++ title ++ " \u{2500}\u{2500} {s}:{d}:{d}\n\n{s}\n", .{ file, h.line, h.column, lineOf(src, h.line) });
        try out.appendNTimes(a, '^', h.name.len);
        try out.print(a, "\n\n`{s}` can hold a list of {s} while this `while` loop changes {s}. In a build for release, roc\ncan then change the list of `{s}` too. `boink dev` and `boink test` do not show this fault of roc.\n\nHint: Keep what you need from the list in place of the list, such as its length, or use `for` in place\nof `while`.\n\n", .{ h.name, variable, variable, h.name });
    }
}

fn lineOf(src: []const u8, line: u32) []const u8 {
    var lines = std.mem.splitScalar(u8, src, '\n');
    for (1..line) |_| _ = lines.next();
    return std.mem.trim(u8, lines.next() orelse "", " \t\r");
}

test "find: a list that a name holds over a call in a while loop" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Row = struct { take: []const u8 = "old = $b.marks", call: []const u8 = "$b = $b.bump()", read: []const u8 = "show!(old)", loop: []const u8 = "while $b.n < 3", held: usize };
    for ([_]Row{
        .{ .held = 1 },
        .{ .take = "old = $b", .read = "show!(old.marks)", .held = 1 },
        .{ .take = "old = { l: $b.marks, n }", .read = "show!(old.l)", .held = 1 },
        .{ .take = "old = [$b.marks]", .read = "all = List.len(old)", .held = 1 },
        .{ .take = "old = Some(\n\t\t\t$b.marks,\n\t\t)", .read = "match old {\n\t\t\tSome(l) => show!(l)\n\t\t}", .held = 1 },
        .{ .read = "echo!(\"${old}\")", .held = 1 },
        .{ .call = "$b = bump($b, 1)", .held = 1 },
        .{ .call = "if n > 1 {\n\t\t\t$b = $b.bump()\n\t\t}", .held = 1 },
        .{ .call = "$b = { ..$b, marks: $b.marks.set(0, 1) ?? [] }", .held = 1 },
        // An inner loop: one report.
        .{ .take = "while $b.k < 2 {\n\t\t\told = $b.marks", .read = "\tshow!(old)\n\t\t}", .held = 1 },
        // Read before the call, a number, another field, a copy, and a loop that is right.
        .{ .call = "show!(old)", .read = "$b = $b.bump()", .held = 0 },
        .{ .take = "old = $b.marks.get(0) ?? 0", .held = 0 },
        .{ .take = "old = $b.marks.map(|x| x)", .held = 0 },
        .{ .take = "old = \"${$b.name}\"", .held = 0 },
        .{ .take = "old = $b.n", .read = "if old + 1 == $b.n {}", .held = 0 },
        .{ .take = "old = $b.n", .read = "if old % 2 == 0 {\n\t\t\tshow!(old)\n\t\t}", .held = 0 },
        .{ .take = "old = $b", .call = "$b = $b.plus_wrap(1)", .held = 0 },
        .{ .take = "old = $b.next", .call = "$b = { ..$b, late: $b.late.turn(1) }", .held = 0 },
        .{ .read = "show!($b.old)", .held = 0 },
        .{ .loop = "for _ in turns", .held = 0 },
    }) |row| {
        const src = try std.fmt.allocPrint(a, "f! = |n| {{\n\tvar $b = new(n)\n\t{s} {{\n\t\t{s}\n\t\t{s}\n\t\t{s}\n\t}}\n}}\n", .{ row.loop, row.take, row.call, row.read });
        errdefer std.debug.print("{s}", .{src});
        try std.testing.expectEqual(row.held, (try find(a, src)).len);
    }
    // A text that is no Roc.
    try std.testing.expectEqual(0, (try find(a, "while {\n\told = $b }}")).len);
}
