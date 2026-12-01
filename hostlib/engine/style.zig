//! One declaration of a `style` attribute (`Html.style_of`): a style hole sets one property, so
//! a value that would end its declaration, or reach past it, is left out with its name. The
//! value is read with the token rules of CSS Syntax 3 (Tokenization); where readers of CSS can
//! differ, it is refused. `View.keeps_style` is the same rule, and test/styles.txt holds both to
//! one table (hostlib/tables_test.zig).

const std = @import("std");

/// The brackets that can be open at the same time.
const DEPTH = 32;

/// Whether `name: v` is one declaration. O(len), no allocation. Refused: a name that is not
/// made of letters, digits, `-`, `_` and non-ASCII characters; a `;` or a `{` outside brackets;
/// a `!` (so `!important`); a NUL; a bracket with no partner; a string, comment or `url(` with no end;
/// a newline in a string, a `\` at the end or before a newline; a function
/// whose name ends in `url`.
pub fn keeps(name: []const u8, v: []const u8) bool {
    if (name.len == 0) return false;
    for (name) |c| if (!isWord(c)) return false;
    var close: [DEPTH]u8 = undefined;
    var depth: usize = 0;
    var i: usize = 0;
    while (i < v.len) {
        const c = v[i];
        if (isWord(c) or c == '\\') {
            const start = i;
            while (isWord(at(v, i)) or at(v, i) == '\\') i = (charAt(v, i) orelse return false).end;
            if (at(v, i) != '(') continue;
            // `(` right after a number, `#hash` or `@word` is in no valid CSS.
            if (!isFunction(v, start)) return false;
            const before = beforeUrl(v, start, i) orelse continue;
            // Some readers end a word early (at a character that is no ASCII, after the range of
            // `u+a`) and read `url(` after it, so no function has a name that ends in `url`.
            if (before > 0) return false;
            // Text right after `url(` is one token; the next round opens the one of a string.
            const k = skipSpace(v, i + 1);
            if (at(v, k) != '"' and at(v, k) != '\'') i = urlEnd(v, k) orelse return false;
            continue;
        }
        if (c == '"' or c == '\'') {
            i = stringEnd(v, i) orelse return false;
            continue;
        }
        if (c == '/' and at(v, i + 1) == '*') {
            i += 2;
            while (i < v.len and !(v[i] == '*' and at(v, i + 1) == '/')) i += 1;
            if (i == v.len) return false;
            i += 2;
            continue;
        }
        switch (c) {
            '(', '[', '{' => {
                if (depth == DEPTH or (c == '{' and depth == 0)) return false;
                close[depth] = if (c == '(') ')' else c + 2;
                depth += 1;
            },
            ')', ']', '}' => {
                if (depth == 0 or close[depth - 1] != c) return false;
                depth -= 1;
            },
            ';' => if (depth == 0) return false,
            '!', 0 => return false,
            else => {},
        }
        i += 1;
    }
    return depth == 0;
}

/// A character of an identifier, or of a number.
fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c >= 0x80;
}

fn isSpace(c: u8) bool {
    return c == ' ' or c == '\t' or isNewline(c);
}

fn isNewline(c: u8) bool {
    return c == '\n' or c == '\r' or c == '\x0C';
}

/// The byte at `i`, 0 past the end.
fn at(v: []const u8, i: usize) u8 {
    return if (i < v.len) v[i] else 0;
}

fn skipSpace(v: []const u8, from: usize) usize {
    var i = from;
    while (isSpace(at(v, i))) i += 1;
    return i;
}

const Char = struct { char: u32, end: usize };

/// The character of a word at `i`, an escape decoded. Null: the `\` escapes nothing.
fn charAt(v: []const u8, i: usize) ?Char {
    if (v[i] != '\\') return .{ .char = v[i], .end = i + 1 };
    const c = at(v, i + 1);
    if (c == 0 or isNewline(c)) return null;
    var char: u32 = 0;
    var k = i + 1;
    while (k < i + 7) : (k += 1) char = char * 16 + (std.fmt.charToDigit(at(v, k), 16) catch break);
    if (k == i + 1) return .{ .char = c, .end = i + 2 };
    // One whitespace ends a hex escape; CR LF is one.
    if (at(v, k) == '\r' and at(v, k + 1) == '\n') k += 1;
    return .{ .char = char, .end = if (isSpace(at(v, k))) k + 1 else k };
}

/// Whether the word at `start`, with a `(` after it, names a function.
fn isFunction(v: []const u8, start: usize) bool {
    if (start > 0 and (v[start - 1] == '#' or v[start - 1] == '@')) return false;
    const k = if (v[start] == '-') start + 1 else start;
    const c = at(v, k);
    return (isWord(c) or c == '\\') and !std.ascii.isDigit(c);
}

/// The count of what is before the `url` at the end of the word from `start` to `end`, in any
/// case and with any escapes. Null: the word ends in something else.
fn beforeUrl(v: []const u8, start: usize, end: usize) ?usize {
    var i = start;
    var n: usize = 0;
    var match: usize = 0;
    while (i < end) : (n += 1) {
        const c = charAt(v, i) orelse return null;
        const char = c.char | 0x20;
        match = if (char == 'u') 1 else if ((match == 1 and char == 'r') or (match == 2 and char == 'l')) match + 1 else 0;
        i = c.end;
    }
    return if (match == 3) n - 3 else null;
}

/// The place after the `)` of a `url(` whose text starts at `from`.
fn urlEnd(v: []const u8, from: usize) ?usize {
    var i = from;
    while (i < v.len) : (i += 1) {
        const c = v[i];
        if (c == ')') return i + 1;
        if (isSpace(c)) {
            i = skipSpace(v, i);
            return if (at(v, i) == ')') i + 1 else null;
        }
        if (c < ' ' or c == 0x7F or c == '"' or c == '\'' or c == '(') return null;
        if (c == '\\') {
            i += 1;
            if (at(v, i) == 0 or isNewline(v[i])) return null;
        }
    }
    return null;
}

/// The place after the end of the string at `start`.
fn stringEnd(v: []const u8, start: usize) ?usize {
    var i = start + 1;
    while (i < v.len) : (i += 1) {
        const c = v[i];
        if (c == v[start]) return i + 1;
        if (isNewline(c)) return null;
        // An escaped newline goes on; the LF of an escaped CR LF is refused as one of its own.
        if (c == '\\') i += 1;
    }
    return null;
}
