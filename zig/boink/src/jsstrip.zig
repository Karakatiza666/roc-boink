//! Strip the comments and the indentation of a JavaScript file: the port of
//! scripts/strip-js-comments.mjs, so that `boink build` and `boink site` need no Node.
//! Same input, same bytes out (scripts/jsstrip.test.mjs).
//!
//! A tokenizer, not a pattern over lines: strings, regular expressions and template literals
//! (`${}` nested to any depth) are read as the language reads them. A `/` is a regular expression
//! or division by the token before it; where that is not known, the strip fails rather than guess.
//! Kept: `/*!`, `@license`, `@preserve`, `//# sourceMappingURL=`, `//# sourceURL=`, a `#!` line.
//! The spaces and tabs at the start of a line go too, but not in a token of several lines.
//! Then the output must give the tokens of the input, less the comments, or the strip fails.
//!
//! One difference: any non-ASCII character that is not white space is read as a name character
//! (valid JavaScript has no other there), and a file that is not UTF-8 is refused.

const std = @import("std");
const Allocator = std.mem.Allocator;
const eql = std.mem.eql;
const startsWith = std.mem.startsWith;

pub const Error = error{ Strip, OutOfMemory };

pub const Type = enum { name, num, str, regex, template, punct, comment };

pub const Token = struct {
    type: Type,
    start: usize,
    value: []const u8,
    /// For `)`, `]` and `}`: whether a `/` after it starts a regular expression; null: unknown.
    after: ?bool = null,
};

const Open = struct { open: enum { paren, bracket, brace, dollar }, after: ?bool = null };

/// Longest first.
const puncts = [_][]const u8{ ">>>=", "...", "===", "!==", "**=", "<<=", ">>=", ">>>", "&&=", "||=", "??=", "=>", "==", "!=", "<=", ">=", "&&", "||", "??", "?.", "++", "--", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "**", "<<", ">>" };
/// Names after which an expression starts.
const before_expr = [_][]const u8{ "return", "typeof", "instanceof", "in", "new", "delete", "void", "throw", "case", "do", "else", "yield", "await", "extends" };
/// Tokens after which a `{` opens a block, and after which it opens an object literal.
const block_after = [_][]const u8{ ";", "{", "}", "else", "do", "try", "finally" };
const object_after = [_][]const u8{ "=", "(", ",", "[", "?", "||", "&&", "??", "!", "return", "${", "...", "+", "-", "==", "===", "!=", "!==" };

fn oneOf(s: []const u8, list: []const []const u8) bool {
    for (list) |x| if (eql(u8, s, x)) return true;
    return false;
}

const Cp = struct { c: u21, len: usize };

/// The character at `i` of valid UTF-8.
fn cpAt(s: []const u8, i: usize) Cp {
    const b = s[i];
    if (b < 0x80) return .{ .c = b, .len = 1 };
    const len: usize = if (b < 0xe0) 2 else if (b < 0xf0) 3 else 4;
    var c: u21 = b & (@as(u8, 0x7f) >> @intCast(len));
    for (s[i + 1 ..][0 .. len - 1]) |x| c = c << 6 | (x & 0x3f);
    return .{ .c = c, .len = len };
}

/// The character that ends at `i` (i > 0).
fn cpBefore(s: []const u8, i: usize) Cp {
    var j = i - 1;
    while (s[j] & 0xc0 == 0x80) j -= 1;
    return cpAt(s, j);
}

fn isLt(c: u21) bool {
    return c == '\n' or c == '\r' or c == 0x2028 or c == 0x2029;
}

/// `\s` of JavaScript.
fn isSpace(c: u21) bool {
    return switch (c) {
        '\t', '\n', 0x0b, 0x0c, '\r', ' ', 0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff => true,
        else => false,
    };
}

/// The white space that may stand beside a comment on its line.
fn isBlank(c: u21) bool {
    return switch (c) {
        ' ', '\t', 0x0c, 0x0b, 0xfeff, 0xa0 => true,
        else => false,
    };
}

fn isIdAscii(c: u21) bool {
    return c < 0x80 and (std.ascii.isAlphanumeric(@intCast(c)) or c == '_' or c == '$' or c == '\\');
}

/// A character that goes on with a name. From U+D800 up every character does.
fn isNamePart(c: u21) bool {
    if (c < 0x80) return isIdAscii(c);
    return c >= 0xd800 or !isSpace(c);
}

fn isNameStart(c: u21) bool {
    if (c < 0x80) return std.ascii.isAlphabetic(@intCast(c)) or c == '$' or c == '_' or c == '\\' or c == '#';
    return isNamePart(c);
}

fn digits(s: []const u8, from: usize) usize {
    var i = from;
    while (i < s.len and (std.ascii.isDigit(s[i]) or s[i] == '_')) i += 1;
    return i;
}

/// The length of the number at the start of `s`; 0: none.
fn numberLen(s: []const u8) usize {
    if (s.len > 2 and s[0] == '0' and std.mem.indexOfScalar(u8, "xXoObB", s[1]) != null) {
        var i: usize = 2;
        while (i < s.len and (std.ascii.isHex(s[i]) or s[i] == '_')) i += 1;
        if (i > 2) return if (i < s.len and s[i] == 'n') i + 1 else i;
    }
    var i: usize = 0;
    if (std.ascii.isDigit(s[0])) {
        i = digits(s, 0);
        if (i < s.len and s[i] == '.') i = digits(s, i + 1);
    } else if (s.len > 1 and s[0] == '.' and std.ascii.isDigit(s[1])) {
        i = digits(s, 1);
    } else return 0;
    if (i < s.len and (s[i] == 'e' or s[i] == 'E')) {
        var j = i + 1;
        if (j < s.len and (s[j] == '+' or s[j] == '-')) j += 1;
        if (j < s.len and std.ascii.isDigit(s[j])) i = digits(s, j);
    }
    return if (i < s.len and s[i] == 'n') i + 1 else i;
}

const Lexer = struct {
    a: Allocator,
    src: []const u8,
    why: *[]const u8,
    i: usize = 0,
    out: std.ArrayList(Token) = .empty,
    stack: std.ArrayList(Open) = .empty,
    /// The last two tokens that are not comments.
    prev: ?Token = null,
    prev_prev: ?Token = null,

    fn fail(l: *Lexer, what: []const u8, detail: []const u8) Error {
        const line = std.mem.count(u8, l.src[0..@min(l.i, l.src.len)], "\n") + 1;
        l.why.* = try std.fmt.allocPrint(l.a, "strip-js-comments: {s}{s} at offset {d} (line {d})", .{ what, detail, l.i, line });
        return error.Strip;
    }

    fn push(l: *Lexer, t: Type, start: usize, after: ?bool) Error!void {
        const tok: Token = .{ .type = t, .start = start, .value = l.src[start..l.i], .after = after };
        try l.out.append(l.a, tok);
        if (t != .comment) {
            l.prev_prev = l.prev;
            l.prev = tok;
        }
    }

    /// Whether a `/` here starts a regular expression (false: division; null: not known).
    fn regexOk(l: *const Lexer) ?bool {
        const prev = l.prev orelse return true;
        switch (prev.type) {
            .num, .str, .regex => return false,
            .template => return std.mem.endsWith(u8, prev.value, "${"),
            .name => {
                // A property name.
                if (l.prev_prev) |p| if (eql(u8, p.value, ".") or eql(u8, p.value, "?.")) return false;
                // `of` may be a variable.
                if (eql(u8, prev.value, "of")) return null;
                return oneOf(prev.value, &before_expr);
            },
            else => {},
        }
        if (eql(u8, prev.value, "]")) return false;
        if (eql(u8, prev.value, ")") or eql(u8, prev.value, "}")) return prev.after;
        if (eql(u8, prev.value, "++") or eql(u8, prev.value, "--")) return null;
        return true;
    }

    /// Template text from `i` (after a backquote or the `}` of `${`) to a backquote or `${`.
    fn template(l: *Lexer, start: usize) Error!void {
        const src = l.src;
        while (true) {
            if (l.i >= src.len) return l.fail("unterminated template literal", "");
            const c = src[l.i];
            if (c == '\\') {
                l.i += 2;
            } else if (c == '`') {
                l.i += 1;
                break;
            } else if (c == '$' and l.i + 1 < src.len and src[l.i + 1] == '{') {
                l.i += 2;
                try l.stack.append(l.a, .{ .open = .dollar });
                break;
            } else l.i += 1;
        }
        l.i = @min(l.i, src.len);
        try l.push(.template, start, null);
    }

    fn skipLine(l: *Lexer) void {
        l.i = find(l.src, l.i, isLt, true);
    }

    fn run(l: *Lexer) Error!void {
        const src = l.src;
        while (l.i < src.len) {
            const start = l.i;
            const at = cpAt(src, start);
            const c = at.c;
            const next: u8 = if (start + 1 < src.len) src[start + 1] else 0;
            if (isSpace(c)) {
                l.i += at.len;
                continue;
            }
            if ((start == 0 and startsWith(u8, src, "#!")) or (c == '/' and next == '/')) {
                l.skipLine();
                try l.push(.comment, start, null);
                continue;
            }
            if (c == '/' and next == '*') {
                const e = std.mem.indexOfPos(u8, src, start + 2, "*/") orelse return l.fail("unterminated block comment", "");
                l.i = e + 2;
                try l.push(.comment, start, null);
                continue;
            }
            if (c == '/') {
                const ok = l.regexOk() orelse return l.fail("division or a regular expression is not known: a / after ", l.prev.?.value);
                if (ok) {
                    var class = false;
                    l.i += 1;
                    while (true) : (l.i += 1) {
                        if (l.i >= src.len or isLt(cpAt(src, l.i).c)) return l.fail("unterminated regular expression", "");
                        if (src[l.i] == '\\') {
                            l.i += 1;
                            // The escaped character, all of its bytes.
                            if (l.i < src.len) l.i += cpAt(src, l.i).len - 1;
                        } else if (src[l.i] == '[') {
                            class = true;
                        } else if (src[l.i] == ']') {
                            class = false;
                        } else if (src[l.i] == '/' and !class) {
                            break;
                        } else l.i += cpAt(src, l.i).len - 1;
                    }
                    l.i += 1;
                    while (l.i < src.len) {
                        const f = cpAt(src, l.i);
                        if (!(isIdAscii(f.c) or (f.c >= 0x80 and !isSpace(f.c)))) break;
                        l.i += f.len;
                    }
                    try l.push(.regex, start, null);
                    continue;
                }
            }
            if (c == '\'' or c == '"') {
                l.i += 1;
                while (l.i >= src.len or src[l.i] != c) : (l.i += 1) {
                    if (l.i >= src.len or src[l.i] == '\n' or src[l.i] == '\r') return l.fail("unterminated string", "");
                    if (src[l.i] == '\\') l.i += if (startsWith(u8, src[l.i + 1 ..], "\r\n")) 2 else 1;
                }
                l.i += 1;
                try l.push(.str, start, null);
                continue;
            }
            if (c == '`') {
                l.i += 1;
                try l.template(start);
                continue;
            }
            const num = numberLen(src[start..]);
            if (num > 0) {
                l.i += num;
                try l.push(.num, start, null);
                continue;
            }
            if (isNameStart(c)) {
                l.i += at.len;
                while (l.i < src.len) {
                    const f = cpAt(src, l.i);
                    if (!isNamePart(f.c)) break;
                    l.i += f.len;
                }
                try l.push(.name, start, null);
                continue;
            }
            if (c == '}' and l.stack.items.len > 0 and l.stack.items[l.stack.items.len - 1].open == .dollar) {
                _ = l.stack.pop();
                l.i += 1;
                try l.template(start);
                continue;
            }
            var p: []const u8 = src[start..][0..at.len];
            for (puncts) |q| if (startsWith(u8, src[start..], q)) {
                p = q;
                break;
            };
            if (eql(u8, p, "?.") and start + 2 < src.len and std.ascii.isDigit(src[start + 2])) p = "?";
            const before = l.prev;
            l.i += p.len;
            if (eql(u8, p, "(")) {
                const after = if (before) |b| b.type == .name and oneOf(b.value, &.{ "if", "while", "for", "with" }) else false;
                try l.stack.append(l.a, .{ .open = .paren, .after = after });
            } else if (eql(u8, p, "[")) {
                try l.stack.append(l.a, .{ .open = .bracket, .after = false });
            } else if (eql(u8, p, "{")) {
                var after: ?bool = true;
                if (before) |b| {
                    const k = if (b.type == .template) "${" else b.value;
                    after = if (oneOf(k, &block_after)) true else if (oneOf(k, &object_after)) false else null;
                }
                try l.stack.append(l.a, .{ .open = .brace, .after = after });
            } else if (eql(u8, p, ")") or eql(u8, p, "]") or eql(u8, p, "}")) {
                const o = l.stack.pop() orelse return l.fail("unbalanced ", p);
                const want: @TypeOf(o.open) = if (p[0] == ')') .paren else if (p[0] == ']') .bracket else .brace;
                if (o.open != want) return l.fail("unbalanced ", p);
                try l.push(.punct, start, o.after);
                continue;
            }
            try l.push(.punct, start, null);
        }
        if (l.stack.getLastOrNull()) |o| return l.fail("unclosed ", ([_][]const u8{ "(", "[", "{", "${" })[@backingInt(o.open)]);
    }
};

/// The tokens of `src`, which is valid UTF-8, with its comments.
pub fn tokenize(a: Allocator, src: []const u8, why: *[]const u8) Error![]const Token {
    var l: Lexer = .{ .a = a, .src = src, .why = why };
    try l.run();
    return l.out.items;
}

/// A license comment, a source map or source URL line, a `#!` line.
fn kept(s: []const u8) bool {
    if (startsWith(u8, s, "/*!") or startsWith(u8, s, "#!")) return true;
    if (std.mem.indexOf(u8, s, "@license") != null or std.mem.indexOf(u8, s, "@preserve") != null) return true;
    if (s.len < 4 or !startsWith(u8, s, "//") or (s[2] != '#' and s[2] != '@') or s[3] != ' ') return false;
    return startsWith(u8, s[4..], "sourceMappingURL=") or startsWith(u8, s[4..], "sourceURL=");
}

/// The first character of `s[from..]` of which `f` is `want`, else `s.len`.
fn find(s: []const u8, from: usize, f: *const fn (u21) bool, want: bool) usize {
    var i = from;
    while (i < s.len) {
        const c = cpAt(s, i);
        if (f(c.c) == want) break;
        i += c.len;
    }
    return i;
}

/// `at` moved back over the blanks before it, not past `limit`.
fn backBlanks(src: []const u8, at: usize, limit: usize) usize {
    var b = at;
    while (b > limit) {
        const c = cpBefore(src, b);
        if (!isBlank(c.c)) break;
        b -= c.len;
    }
    return b;
}

/// `src` (no comments but the kept ones) without the spaces and tabs at the start of each line that
/// is not inside a token.
fn dedent(a: Allocator, src: []const u8, why: *[]const u8) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    // `at` is at the start of a line, or after its spaces and tabs.
    var start = true;
    const tokens = try tokenize(a, src, why);
    for (0..tokens.len + 1) |k| {
        const value = if (k < tokens.len) tokens[k].value else "";
        const end = if (k < tokens.len) tokens[k].start else src.len;
        // Only white space is between two tokens.
        while (at < end) {
            const c = cpAt(src, at);
            if (!start or (c.c != ' ' and c.c != '\t')) {
                try out.appendSlice(a, src[at..][0..c.len]);
                start = isLt(c.c);
            }
            at += c.len;
        }
        try out.appendSlice(a, value);
        at += value.len;
        start = false;
    }
    return out.items;
}

/// `src` without its comments (but the kept ones) and its indentation. `a` is an
/// arena: the result and the reason of `error.Strip` (in `why`) are in it, with the work data.
pub fn strip(a: Allocator, src: []const u8, why: *[]const u8) Error![]const u8 {
    why.* = "";
    if (!std.unicode.utf8ValidateSlice(src)) {
        why.* = "strip-js-comments: the file is not UTF-8";
        return error.Strip;
    }
    const tokens = try tokenize(a, src, why);
    var cs: std.ArrayList([2]usize) = .empty;
    for (tokens) |t| if (t.type == .comment and !kept(t.value)) try cs.append(a, .{ t.start, t.start + t.value.len });
    var out: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    var k: usize = 0;
    while (k < cs.items.len) {
        // A run: comments with only white space (line breaks too) between them.
        const s = cs.items[k][0];
        var e = cs.items[k][1];
        k += 1;
        while (k < cs.items.len and find(src[0..cs.items[k][0]], e, isSpace, false) == cs.items[k][0]) : (k += 1) e = cs.items[k][1];
        var ls = s;
        while (ls > 0) {
            const c = cpBefore(src, ls);
            if (isLt(c.c)) break;
            ls -= c.len;
        }
        const le = find(src, e, isLt, true);
        const code_before = find(src[0..s], ls, isBlank, false) != s;
        // The first character after the comment that is not blank.
        const after = find(src[0..le], e, isBlank, false);
        const code_after = after != le;
        if (!code_before and !code_after) {
            // Only comments on these lines: the lines go, with the line break after them.
            try out.appendSlice(a, src[at..ls]);
            at = if (startsWith(u8, src[le..], "\r\n")) le + 2 else if (le < src.len) le + cpAt(src, le).len else src.len;
        } else if (!code_after) {
            // After code: the comment and the blanks before it; the line break stays.
            try out.appendSlice(a, src[at..backBlanks(src, s, ls)]);
            at = le;
        } else {
            // Code after it on its last line.
            if (code_before and find(src[0..e], s, isLt, true) != e) {
                // Code on both sides of a line break in the comment: a line break, for ASI.
                try out.appendSlice(a, src[at..backBlanks(src, s, ls)]);
                try out.append(a, '\n');
                at = after;
            } else {
                // A space where tokens touch the comment on both sides; else the blanks after it go.
                const spaced = s > 0 and isSpace(cpBefore(src, s).c);
                try out.appendSlice(a, src[at..s]);
                if (!spaced and code_before) try out.append(a, ' ');
                at = if (spaced or !code_before) after else e;
            }
        }
    }
    try out.appendSlice(a, src[at..]);
    const text = try dedent(a, out.items, why);
    // The proof of the output: its tokens are the input's, less the comments that went.
    const got = try tokenize(a, text, why);
    var n: usize = 0;
    for (tokens) |t| {
        if (t.type == .comment and !kept(t.value)) continue;
        while (n < got.len and got[n].type == .comment and !kept(got[n].value)) n += 1;
        if (n >= got.len or got[n].type != t.type or !eql(u8, got[n].value, t.value)) return differs(why);
        n += 1;
    }
    while (n < got.len and got[n].type == .comment and !kept(got[n].value)) n += 1;
    if (n != got.len) return differs(why);
    return text;
}

fn differs(why: *[]const u8) Error {
    why.* = "strip-js-comments: the output does not give the tokens of the input";
    return error.Strip;
}

test "strip" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var why: []const u8 = "";
    try std.testing.expectEqualStrings("a = b / c; e = /x/g.test(f)\n", try strip(a, "a = b / c; e = /x/g.test(f) // c\n", &why));
    try std.testing.expectEqualStrings("a = b\nc()\n", try strip(a, "a = b /* x\n */ c()\n", &why));
    try std.testing.expectEqualStrings("t = `a ${ `b ${x }` }`;\n", try strip(a, "// d\nt = `a ${ `b ${x /* c */}` }`; // e\n", &why));
    try std.testing.expectError(error.Strip, strip(a, "x++ / 2 // c\n", &why));
    try std.testing.expect(std.mem.indexOf(u8, why, "not known") != null);
    try std.testing.expectError(error.Strip, strip(a, "s = \"a", &why));
    try std.testing.expectError(error.Strip, strip(a, "// \xff\n", &why));
}
