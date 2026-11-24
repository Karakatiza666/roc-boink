//! CSS Syntax Level 3 tokenizer (docs/gpu/styling-css.md 4.1; CSS M1).
//!
//! Identifiers, hashes, strings, functions and at-keywords keep a slice of the
//! source when they contain no escape; an escaped one (`.w-1\/2`, `.md\:p-8`) is
//! unescaped into the arena. Numbers keep their value and whether they were written
//! as integers. Comments are dropped; whitespace runs become one token. Every token
//! keeps its byte offset (`at`) for `sheet:line:col` check lines.
const std = @import("std");

pub const Kind = enum(u8) {
    ident,
    function,
    at_keyword,
    hash,
    string,
    bad_string,
    url,
    bad_url,
    delim,
    number,
    percentage,
    dimension,
    whitespace,
    cdo,
    cdc,
    colon,
    semicolon,
    comma,
    lbracket,
    rbracket,
    lparen,
    rparen,
    lbrace,
    rbrace,
    /// Not produced by the tokenizer: a theme role (`--boink-*` on a window), resolved
    /// by the host at draw time (`text` is the role's wire name, `primary_hover`).
    theme_token,
};

pub const Token = struct {
    kind: Kind,
    /// ident, function (name), at_keyword (name), hash (name), string, url, dimension
    /// (unit), delim (the character, as bytes).
    text: []const u8 = "",
    num: f64 = 0,
    /// number/dimension written without a fraction or exponent; hash: an "id" hash.
    flag: bool = false,
    at: u32 = 0,

    pub fn isIdent(t: Token, name: []const u8) bool {
        return t.kind == .ident and std.ascii.eqlIgnoreCase(t.text, name);
    }

    pub fn isDelim(t: Token, c: u8) bool {
        return t.kind == .delim and t.text.len == 1 and t.text[0] == c;
    }
};

pub const Error = std.mem.Allocator.Error;

fn isNameStart(c: u8) bool {
    return std.ascii.isAlphabetic(c) or c == '_' or c >= 0x80;
}

fn isName(c: u8) bool {
    return isNameStart(c) or std.ascii.isDigit(c) or c == '-';
}

fn validEscape(s: []const u8, i: usize) bool {
    return i + 1 < s.len and s[i] == '\\' and s[i + 1] != '\n';
}

fn startsIdent(s: []const u8, i: usize) bool {
    if (i >= s.len) return false;
    const c = s[i];
    if (c == '-') {
        if (i + 1 >= s.len) return false;
        const d = s[i + 1];
        return isNameStart(d) or d == '-' or validEscape(s, i + 1);
    }
    if (isNameStart(c)) return true;
    return validEscape(s, i);
}

fn startsNumber(s: []const u8, i: usize) bool {
    if (i >= s.len) return false;
    const c = s[i];
    if (std.ascii.isDigit(c)) return true;
    if (c == '+' or c == '-') {
        if (i + 1 < s.len and std.ascii.isDigit(s[i + 1])) return true;
        return i + 2 < s.len and s[i + 1] == '.' and std.ascii.isDigit(s[i + 2]);
    }
    if (c == '.') return i + 1 < s.len and std.ascii.isDigit(s[i + 1]);
    return false;
}

pub const Tokenizer = struct {
    src: []const u8,
    i: usize = 0,
    arena: std.mem.Allocator,

    /// Consume one escape at `t.i` (after the backslash), appending its UTF-8 bytes.
    fn escape(t: *Tokenizer, out: *std.ArrayList(u8)) Error!void {
        const s = t.src;
        if (t.i >= s.len) {
            try out.appendSlice(t.arena, "\u{FFFD}");
            return;
        }
        if (std.ascii.isHex(s[t.i])) {
            var v: u32 = 0;
            var n: usize = 0;
            while (n < 6 and t.i < s.len and std.ascii.isHex(s[t.i])) : (n += 1) {
                v = v * 16 + (std.fmt.charToDigit(s[t.i], 16) catch 0);
                t.i += 1;
            }
            if (t.i < s.len and std.ascii.isWhitespace(s[t.i])) t.i += 1;
            if (v == 0 or v > 0x10FFFF or (v >= 0xD800 and v <= 0xDFFF)) v = 0xFFFD;
            var buf: [4]u8 = undefined;
            const len = std.unicode.utf8Encode(@intCast(v), &buf) catch 0;
            try out.appendSlice(t.arena, buf[0..len]);
            return;
        }
        try out.append(t.arena, s[t.i]);
        t.i += 1;
    }

    /// A name at `t.i`: a source slice when it has no escape.
    fn name(t: *Tokenizer) Error![]const u8 {
        const s = t.src;
        const start = t.i;
        while (t.i < s.len and isName(s[t.i])) t.i += 1;
        if (!validEscape(s, t.i)) return s[start..t.i];
        var out: std.ArrayList(u8) = .empty;
        try out.appendSlice(t.arena, s[start..t.i]);
        while (t.i < s.len) {
            if (isName(s[t.i])) {
                try out.append(t.arena, s[t.i]);
                t.i += 1;
            } else if (validEscape(s, t.i)) {
                t.i += 1;
                try t.escape(&out);
            } else break;
        }
        return out.items;
    }

    fn number(t: *Tokenizer) struct { f64, bool } {
        const s = t.src;
        const start = t.i;
        var int = true;
        if (t.i < s.len and (s[t.i] == '+' or s[t.i] == '-')) t.i += 1;
        while (t.i < s.len and std.ascii.isDigit(s[t.i])) t.i += 1;
        if (t.i + 1 < s.len and s[t.i] == '.' and std.ascii.isDigit(s[t.i + 1])) {
            int = false;
            t.i += 1;
            while (t.i < s.len and std.ascii.isDigit(s[t.i])) t.i += 1;
        }
        if (t.i + 1 < s.len and (s[t.i] == 'e' or s[t.i] == 'E')) {
            var j = t.i + 1;
            if (j < s.len and (s[j] == '+' or s[j] == '-')) j += 1;
            if (j < s.len and std.ascii.isDigit(s[j])) {
                int = false;
                t.i = j;
                while (t.i < s.len and std.ascii.isDigit(s[t.i])) t.i += 1;
            }
        }
        var text = s[start..t.i];
        if (text.len > 0 and text[0] == '+') text = text[1..];
        return .{ std.fmt.parseFloat(f64, text) catch 0, int };
    }

    fn string(t: *Tokenizer, q: u8) Error!Token {
        const s = t.src;
        const at: u32 = @intCast(t.i);
        t.i += 1;
        var out: std.ArrayList(u8) = .empty;
        const start = t.i;
        var plain = true;
        while (t.i < s.len) {
            const c = s[t.i];
            if (c == q) {
                t.i += 1;
                return .{ .kind = .string, .text = if (plain) s[start .. t.i - 1] else out.items, .at = at };
            }
            if (c == '\n') return .{ .kind = .bad_string, .at = at };
            if (c == '\\') {
                if (plain) {
                    try out.appendSlice(t.arena, s[start..t.i]);
                    plain = false;
                }
                t.i += 1;
                if (t.i < s.len and s[t.i] == '\n') {
                    t.i += 1;
                    continue;
                }
                try t.escape(&out);
                continue;
            }
            if (!plain) try out.append(t.arena, c);
            t.i += 1;
        }
        return .{ .kind = .string, .text = if (plain) s[start..t.i] else out.items, .at = at };
    }

    fn url(t: *Tokenizer, at: u32) Error!Token {
        const s = t.src;
        while (t.i < s.len and std.ascii.isWhitespace(s[t.i])) t.i += 1;
        var out: std.ArrayList(u8) = .empty;
        while (t.i < s.len) {
            const c = s[t.i];
            if (c == ')') {
                t.i += 1;
                return .{ .kind = .url, .text = out.items, .at = at };
            }
            if (std.ascii.isWhitespace(c)) {
                while (t.i < s.len and std.ascii.isWhitespace(s[t.i])) t.i += 1;
                if (t.i < s.len and s[t.i] == ')') continue;
                break;
            }
            if (c == '"' or c == '\'' or c == '(') break;
            if (c == '\\') {
                t.i += 1;
                try t.escape(&out);
                continue;
            }
            try out.append(t.arena, c);
            t.i += 1;
        }
        // A bad url: skip to the closing paren.
        while (t.i < s.len and s[t.i] != ')') : (t.i += 1) {
            if (validEscape(s, t.i)) t.i += 1;
        }
        if (t.i < s.len) t.i += 1;
        return .{ .kind = .bad_url, .at = at };
    }

    /// The next token, or null at the end.
    pub fn next(t: *Tokenizer) Error!?Token {
        const s = t.src;
        // Comments.
        while (t.i + 1 < s.len and s[t.i] == '/' and s[t.i + 1] == '*') {
            const end = std.mem.indexOfPos(u8, s, t.i + 2, "*/") orelse s.len;
            t.i = @min(s.len, end + 2);
        }
        if (t.i >= s.len) return null;
        const at: u32 = @intCast(t.i);
        const c = s[t.i];
        if (std.ascii.isWhitespace(c)) {
            while (t.i < s.len and std.ascii.isWhitespace(s[t.i])) t.i += 1;
            return .{ .kind = .whitespace, .at = at };
        }
        if (c == '"' or c == '\'') return try t.string(c);
        if (startsNumber(s, t.i)) {
            const n = t.number();
            if (startsIdent(s, t.i)) {
                const unit = try t.name();
                return .{ .kind = .dimension, .num = n[0], .flag = n[1], .text = unit, .at = at };
            }
            if (t.i < s.len and s[t.i] == '%') {
                t.i += 1;
                return .{ .kind = .percentage, .num = n[0], .flag = n[1], .at = at };
            }
            return .{ .kind = .number, .num = n[0], .flag = n[1], .at = at };
        }
        if (std.mem.startsWith(u8, s[t.i..], "-->")) {
            t.i += 3;
            return .{ .kind = .cdc, .at = at };
        }
        if (startsIdent(s, t.i)) {
            const nm = try t.name();
            if (t.i < s.len and s[t.i] == '(') {
                t.i += 1;
                if (std.ascii.eqlIgnoreCase(nm, "url")) {
                    var j = t.i;
                    while (j < s.len and std.ascii.isWhitespace(s[j])) j += 1;
                    if (j >= s.len or (s[j] != '"' and s[j] != '\'')) return try t.url(at);
                }
                return .{ .kind = .function, .text = nm, .at = at };
            }
            return .{ .kind = .ident, .text = nm, .at = at };
        }
        switch (c) {
            '#' => {
                if (t.i + 1 < s.len and (isName(s[t.i + 1]) or validEscape(s, t.i + 1))) {
                    t.i += 1;
                    const is_id = startsIdent(s, t.i);
                    return .{ .kind = .hash, .text = try t.name(), .flag = is_id, .at = at };
                }
            },
            '@' => if (startsIdent(s, t.i + 1)) {
                t.i += 1;
                return .{ .kind = .at_keyword, .text = try t.name(), .at = at };
            },
            '<' => if (std.mem.startsWith(u8, s[t.i..], "<!--")) {
                t.i += 4;
                return .{ .kind = .cdo, .at = at };
            },
            '-' => if (std.mem.startsWith(u8, s[t.i..], "-->")) {
                t.i += 3;
                return .{ .kind = .cdc, .at = at };
            },
            '(' => return t.single(.lparen, at),
            ')' => return t.single(.rparen, at),
            '[' => return t.single(.lbracket, at),
            ']' => return t.single(.rbracket, at),
            '{' => return t.single(.lbrace, at),
            '}' => return t.single(.rbrace, at),
            ':' => return t.single(.colon, at),
            ';' => return t.single(.semicolon, at),
            ',' => return t.single(.comma, at),
            else => {},
        }
        // A delimiter: one UTF-8 sequence.
        const len = std.unicode.utf8ByteSequenceLength(c) catch 1;
        const end = @min(s.len, t.i + len);
        const d = s[t.i..end];
        t.i = end;
        return .{ .kind = .delim, .text = d, .at = at };
    }

    fn single(t: *Tokenizer, k: Kind, at: u32) Token {
        t.i += 1;
        return .{ .kind = k, .at = at };
    }
};

/// Every token of `src` (whitespace runs kept as one token).
pub fn tokenize(arena: std.mem.Allocator, src: []const u8) Error![]Token {
    var t = Tokenizer{ .src = src, .arena = arena };
    var out: std.ArrayList(Token) = .empty;
    while (try t.next()) |tok| try out.append(arena, tok);
    return out.items;
}

/// 1-based line and column of byte offset `at`.
pub fn lineCol(src: []const u8, at: u32) struct { u32, u32 } {
    var line: u32 = 1;
    var col: u32 = 1;
    for (src[0..@min(src.len, at)]) |c| {
        if (c == '\n') {
            line += 1;
            col = 1;
        } else col += 1;
    }
    return .{ line, col };
}

/// Tokens back to CSS text (for check lines and dumps).
pub fn write(toks: []const Token, out: *std.ArrayList(u8), a: std.mem.Allocator) Error!void {
    for (toks) |t| {
        switch (t.kind) {
            .ident => try out.appendSlice(a, t.text),
            .function => {
                try out.appendSlice(a, t.text);
                try out.append(a, '(');
            },
            .at_keyword => {
                try out.append(a, '@');
                try out.appendSlice(a, t.text);
            },
            .hash => {
                try out.append(a, '#');
                try out.appendSlice(a, t.text);
            },
            .string => {
                try out.append(a, '"');
                try out.appendSlice(a, t.text);
                try out.append(a, '"');
            },
            .url => try out.print(a, "url({s})", .{t.text}),
            .bad_string, .bad_url => try out.appendSlice(a, "<bad>"),
            .delim => try out.appendSlice(a, t.text),
            .number => try out.print(a, "{d}", .{t.num}),
            .percentage => try out.print(a, "{d}%", .{t.num}),
            .dimension => try out.print(a, "{d}{s}", .{ t.num, t.text }),
            .whitespace => try out.append(a, ' '),
            .cdo => try out.appendSlice(a, "<!--"),
            .cdc => try out.appendSlice(a, "-->"),
            .colon => try out.append(a, ':'),
            .semicolon => try out.append(a, ';'),
            .comma => try out.appendSlice(a, ", "),
            .lbracket => try out.append(a, '['),
            .rbracket => try out.append(a, ']'),
            .lparen => try out.append(a, '('),
            .rparen => try out.append(a, ')'),
            .lbrace => try out.append(a, '{'),
            .rbrace => try out.append(a, '}'),
            .theme_token => try out.print(a, "@{s}", .{t.text}),
        }
    }
}

const tt = std.testing;

test "tokens: escapes, numbers, dimensions, functions, url, comments" {
    var arena = std.heap.ArenaAllocator.init(tt.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const toks = try tokenize(a, ".w-1\\/2 .md\\:p-8 /* c */ #fff 1.5rem -2px 50% calc(1px) url( a.png ) @media <!-- --> \"s\\\"t\" 1e3 .5");
    var kinds: std.ArrayList(Kind) = .empty;
    for (toks) |t| if (t.kind != .whitespace) try kinds.append(a, t.kind);
    try tt.expectEqualSlices(Kind, &.{ .delim, .ident, .delim, .ident, .hash, .dimension, .dimension, .percentage, .function, .dimension, .rparen, .url, .at_keyword, .cdo, .cdc, .string, .number, .number }, kinds.items);
    try tt.expectEqualStrings("w-1/2", toks[1].text);
    try tt.expectEqualStrings("md:p-8", toks[4].text);
    var it: usize = 0;
    for (toks) |t| {
        if (t.kind == .dimension and std.mem.eql(u8, t.text, "rem")) {
            try tt.expectEqual(@as(f64, 1.5), t.num);
            it += 1;
        }
        if (t.kind == .dimension and std.mem.eql(u8, t.text, "px") and t.num == -2) it += 1;
        if (t.kind == .url) try tt.expectEqualStrings("a.png", t.text);
        if (t.kind == .string) try tt.expectEqualStrings("s\"t", t.text);
        if (t.kind == .number and t.num == 1000) it += 1;
        if (t.kind == .number and t.num == 0.5) it += 1;
    }
    try tt.expectEqual(@as(usize, 4), it);
    const lc = lineCol("a\nbc", 3);
    try tt.expectEqual(@as(u32, 2), lc[0]);
    try tt.expectEqual(@as(u32, 2), lc[1]);
    // Hex escapes: `\31 0` is "10".
    const e = try tokenize(a, ".\\31 0");
    try tt.expectEqualStrings("10", e[1].text);
}
