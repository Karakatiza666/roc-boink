//! P4: a Roc lexer for one template expression, and the scan of its free
//! names (docs/TEMPLATES_DESIGN.md 5.3). No parser: boink copies expressions
//! verbatim and only needs to know which names to bind before them.

const std = @import("std");

pub const Kind = enum {
    lower, // value name, also keywords (see `isKeyword`)
    upper, // tag, type, module
    num,
    str, // a literal piece of a string; `${...}` gives `lparen`/`rparen` (virtual) around its tokens
    chr,
    lparen,
    rparen,
    lbrack,
    rbrack,
    lbrace,
    rbrace,
    pipe, // `|` alone (lambda, pattern alternative)
    comma,
    dot,
    dotdot, // `..` (record update, rest pattern)
    colon,
    eq, // `=`
    fat_arrow, // `=>`
    semicolon,
    op, // any other operator
};

pub const Tok = struct {
    kind: Kind,
    start: u32, // absolute offsets in the source
    end: u32,
    nl_before: bool, // a newline between this token and the one before
    virtual: bool = false,
    effect: bool = false, // `name!`
    /// A `;` before this token, removed by boink (`gen.zig` handler bodies): Roc has no
    /// `;`, so boink turns a top-level `;` into a statement break.
    semi: bool = false,
};

pub const Error = error{ Unclosed, UnclosedString, Unbalanced, OutOfMemory };

pub const Lexed = struct {
    toks: []Tok,
    end: u32, // offset of the unbalanced closer that ended the expression (or the text end)
};

pub const Lexer = struct {
    src: []const u8,
    toks: std.ArrayList(Tok) = .empty,
    gpa: std.mem.Allocator,
    nl: bool = false,
    err_pos: u32 = 0,

    fn push(l: *Lexer, kind: Kind, s: usize, e: usize) !void {
        try l.toks.append(l.gpa, .{ .kind = kind, .start = @intCast(s), .end = @intCast(e), .nl_before = l.nl });
        l.nl = false;
    }

    /// Lex from `p` until a closer with no opener (or the end of `limit`).
    /// Returns the offset of that closer. Public: the language server reads `toks` after an
    /// `Unbalanced` of a half-typed text.
    pub fn until(l: *Lexer, start: usize, limit: usize) Error!usize {
        const s = l.src;
        var p = start;
        var depth: usize = 0;
        while (p < limit) {
            const c = s[p];
            switch (c) {
                ' ', '\t', '\r' => p += 1,
                '\n' => {
                    l.nl = true;
                    p += 1;
                },
                '#' => {
                    while (p < limit and s[p] != '\n') p += 1;
                },
                '"' => p = try l.string(p, limit),
                // A line of a multi-line string: its text is one piece, its `${...}` is code.
                '\\' => p = if (p + 1 < limit and s[p + 1] == '\\') try l.multiLine(p, limit) else try l.operator(p, limit),
                '\'' => {
                    var q = p + 1;
                    while (q < limit and s[q] != '\'') : (q += 1) {
                        if (s[q] == '\\') q += 1;
                    }
                    if (q >= limit) {
                        l.err_pos = @intCast(p);
                        return error.UnclosedString;
                    }
                    try l.push(.chr, p, q + 1);
                    p = q + 1;
                },
                '(', '[', '{' => {
                    try l.push(switch (c) {
                        '(' => .lparen,
                        '[' => .lbrack,
                        else => .lbrace,
                    }, p, p + 1);
                    depth += 1;
                    p += 1;
                },
                ')', ']', '}' => {
                    if (depth == 0) return p;
                    depth -= 1;
                    try l.push(switch (c) {
                        ')' => .rparen,
                        ']' => .rbrack,
                        else => .rbrace,
                    }, p, p + 1);
                    p += 1;
                },
                ',' => {
                    try l.push(.comma, p, p + 1);
                    p += 1;
                },
                ';' => {
                    try l.push(.semicolon, p, p + 1);
                    p += 1;
                },
                else => {
                    if (std.ascii.isDigit(c)) {
                        var q = p + 1;
                        while (q < limit and (std.ascii.isAlphanumeric(s[q]) or s[q] == '_' or
                            (s[q] == '.' and q + 1 < limit and s[q + 1] != '.'))) q += 1;
                        try l.push(.num, p, q);
                        p = q;
                    } else if (std.ascii.isLower(c) or c == '_' or c == '$') {
                        var q = p + 1;
                        while (q < limit and (std.ascii.isAlphanumeric(s[q]) or s[q] == '_')) q += 1;
                        var effect = false;
                        if (q < limit and s[q] == '!' and !(q + 1 < limit and s[q + 1] == '=')) {
                            q += 1;
                            effect = true;
                        }
                        try l.push(.lower, p, q);
                        l.toks.items[l.toks.items.len - 1].effect = effect;
                        p = q;
                    } else if (std.ascii.isUpper(c)) {
                        var q = p + 1;
                        while (q < limit and (std.ascii.isAlphanumeric(s[q]) or s[q] == '_')) q += 1;
                        try l.push(.upper, p, q);
                        p = q;
                    } else {
                        p = try l.operator(p, limit);
                    }
                },
            }
        }
        if (depth != 0) {
            l.err_pos = @intCast(start);
            return error.Unbalanced;
        }
        return limit;
    }

    fn operator(l: *Lexer, p: usize, limit: usize) !usize {
        const s = l.src;
        const two = if (p + 1 < limit) s[p .. p + 2] else s[p .. p + 1];
        const ops2 = [_][]const u8{ "==", "!=", "<=", ">=", "->", "|>", "??", "//", "&&" };
        if (std.mem.eql(u8, two, "=>")) {
            try l.push(.fat_arrow, p, p + 2);
            return p + 2;
        }
        if (std.mem.startsWith(u8, s[p..limit], "..")) {
            var q = p + 2;
            if (q < limit and (s[q] == '<' or s[q] == '=')) {
                q += 1;
                try l.push(.op, p, q);
            } else try l.push(.dotdot, p, q);
            return q;
        }
        for (ops2) |o| if (std.mem.eql(u8, two, o)) {
            try l.push(.op, p, p + 2);
            return p + 2;
        };
        const kind: Kind = switch (s[p]) {
            '|' => .pipe,
            '.' => .dot,
            ':' => .colon,
            '=' => .eq,
            else => .op,
        };
        try l.push(kind, p, p + 1);
        return p + 1;
    }

    /// A `\\` line of a multi-line string, to the end of the line: `.str` pieces and the
    /// tokens of each `${...}`, as in `string`. The first piece starts at the `\\`.
    fn multiLine(l: *Lexer, p0: usize, limit: usize) Error!usize {
        const s = l.src;
        var p = p0 + 2;
        var piece = p0;
        while (p < limit and s[p] != '\n') {
            if (s[p] == '$' and p + 1 < limit and s[p + 1] == '{') {
                try l.push(.str, piece, p);
                try l.push(.lparen, p, p + 2);
                l.toks.items[l.toks.items.len - 1].virtual = true;
                const close = try l.until(p + 2, limit);
                if (close >= limit or s[close] != '}') {
                    l.err_pos = @intCast(p);
                    return error.UnclosedString;
                }
                try l.push(.rparen, close, close + 1);
                l.toks.items[l.toks.items.len - 1].virtual = true;
                p = close + 1;
                piece = p;
            } else p += 1;
        }
        if (p > piece) try l.push(.str, piece, p);
        return p;
    }

    fn string(l: *Lexer, p0: usize, limit: usize) Error!usize {
        const s = l.src;
        var p = p0 + 1;
        var piece = p0;
        while (p < limit) {
            switch (s[p]) {
                '\\' => p += 2,
                '"' => {
                    try l.push(.str, piece, p + 1);
                    return p + 1;
                },
                '\n' => break,
                '$' => {
                    if (p + 1 < limit and s[p + 1] == '{') {
                        try l.push(.str, piece, p);
                        try l.push(.lparen, p, p + 2);
                        l.toks.items[l.toks.items.len - 1].virtual = true;
                        const close = try l.until(p + 2, limit);
                        if (close >= limit or s[close] != '}') {
                            l.err_pos = @intCast(p);
                            return error.UnclosedString;
                        }
                        try l.push(.rparen, close, close + 1);
                        l.toks.items[l.toks.items.len - 1].virtual = true;
                        p = close + 1;
                        piece = p;
                    } else p += 1;
                },
                else => p += 1,
            }
        }
        l.err_pos = @intCast(p0);
        return error.UnclosedString;
    }
};

/// Lex `src[start..]` up to the first unbalanced closer (`}` of a template
/// hole, `)` of an each key). `limit` bounds the scan.
pub fn lexUntilCloser(gpa: std.mem.Allocator, src: []const u8, start: usize, limit: usize, err_pos: *u32) Error!Lexed {
    var l: Lexer = .{ .src = src, .gpa = gpa };
    const end = l.until(start, limit) catch |e| {
        err_pos.* = l.err_pos;
        return e;
    };
    return .{ .toks = try l.toks.toOwnedSlice(gpa), .end = @intCast(end) };
}

/// Lex all of `src[start..limit]`; an unbalanced closer is an error.
pub fn lexAll(gpa: std.mem.Allocator, src: []const u8, start: usize, limit: usize, err_pos: *u32) Error![]Tok {
    const r = try lexUntilCloser(gpa, src, start, limit, err_pos);
    if (r.end != limit) {
        err_pos.* = r.end;
        return error.Unbalanced;
    }
    return r.toks;
}

const keywords = [_][]const u8{ "if", "else", "match", "when", "is", "as", "for", "in", "and", "or", "crash", "dbg", "expect", "return", "break", "var", "import", "while", "not" };

pub fn isKeyword(name: []const u8) bool {
    for (keywords) |k| if (std.mem.eql(u8, k, name)) return true;
    return false;
}

/// A use of a free name: `todo.done` gives name `todo`, path `done`.
pub const Use = struct {
    name: []const u8,
    start: u32,
    path: []const []const u8,
    effect: bool,
    /// The use can be in a lambda body. Never false in one; true too after a lambda that
    /// no `,` or closing bracket ended.
    in_lambda: bool = false,
};

fn isOpen(k: Kind) bool {
    return k == .lparen or k == .lbrack or k == .lbrace;
}
fn isClose(k: Kind) bool {
    return k == .rparen or k == .rbrack or k == .rbrace;
}

/// True when the token before index `i` ends an operand, so a `|` at `i` is
/// not a lambda.
pub fn endsOperand(toks: []const Tok, src: []const u8, i: usize) bool {
    if (i == 0) return false;
    const t = toks[i - 1];
    return switch (t.kind) {
        .lower => !isKeyword(src[t.start..t.end]),
        .upper, .num, .str, .chr, .rparen, .rbrack, .rbrace => true,
        else => false,
    };
}

const Group = struct {
    kind: enum { paren, record, block, match_, other },
    scope_len: usize,
    lambda_scopes: usize = 0, // lambda scopes opened at this level (end at `,`)
    arm_scope: ?usize = null, // match: scope length before the current arm's binders
};

/// The free names of `toks`, in order of appearance, with the field path
/// that follows each use. Binders: lambda parameters, `name =` statements of
/// a block, match arm patterns, `for` patterns.
pub fn freeUses(gpa: std.mem.Allocator, src: []const u8, toks: []const Tok) ![]Use {
    return freeUsesBinders(gpa, src, toks, null);
}

/// `freeUses`, and in `binders` each name the scan binds (a lambda parameter, a `match`
/// pattern name, a `for` pattern name, a block local), at its place: the Roc binders
/// that a handler body must not name like a template name (docs/BOINK_HANDLER_BODIES.md 3.2).
pub fn freeUsesBinders(gpa: std.mem.Allocator, src: []const u8, toks: []const Tok, binders: ?*std.ArrayList(Use)) ![]Use {
    const bind = struct {
        fn add(g: std.mem.Allocator, out: ?*std.ArrayList(Use), name: []const u8, start: u32) !void {
            if (out) |o| try o.append(g, .{ .name = name, .start = start, .path = &.{}, .effect = false });
        }
    }.add;
    var uses: std.ArrayList(Use) = .empty;
    var scope: std.ArrayList([]const u8) = .empty;
    var groups: std.ArrayList(Group) = .empty;
    var lambda_marks: std.ArrayList(usize) = .empty; // scope lengths to restore at the end of the current lambda bodies
    try groups.append(gpa, .{ .kind = .other, .scope_len = 0 });
    var pending_match = false;
    var i: usize = 0;
    while (i < toks.len) : (i += 1) {
        const t = toks[i];
        const text = src[t.start..t.end];
        const g = &groups.items[groups.items.len - 1];
        // Match arm start: a line at the match group's depth with a `=>` on it.
        if (g.kind == .match_ and (t.nl_before or t.semi or (i > 0 and toks[i - 1].kind == .lbrace and groups.items.len > 0)) and !isClose(t.kind)) {
            if (armPatternEnd(toks, i)) |arrow| {
                if (g.arm_scope) |n| scope.shrinkRetainingCapacity(n);
                // A lambda of the arm before this one ends with that arm: its names are gone, so
                // a comma must not go back to them.
                if (lambda_marks.items.len > 0) lambda_marks.items[lambda_marks.items.len - 1] = std.math.maxInt(usize);
                g.arm_scope = scope.items.len;
                var j = i;
                while (j < arrow) : (j += 1) {
                    const pt = toks[j];
                    const ptext = src[pt.start..pt.end];
                    if (pt.kind == .lower and std.mem.eql(u8, ptext, "if")) break;
                    if (pt.kind == .lower and !isKeyword(ptext) and !(j > 0 and toks[j - 1].kind == .dot) and
                        !(j + 1 < toks.len and toks[j + 1].kind == .colon))
                    {
                        try scope.append(gpa, ptext);
                        try bind(gpa, binders, ptext, pt.start);
                    }
                }
                // Guard tokens (after `if`) are uses: scan them normally.
                var k = i;
                while (k < arrow) : (k += 1) {
                    if (toks[k].kind == .lower and std.mem.eql(u8, src[toks[k].start..toks[k].end], "if")) break;
                }
                i = if (k < arrow) k else arrow;
                continue;
            }
        }
        switch (t.kind) {
            .lparen, .lbrack, .lbrace => {
                var kind: @TypeOf(g.kind) = .other;
                if (t.kind == .lparen) kind = .paren;
                if (t.kind == .lbrace) {
                    kind = if (pending_match) .match_ else if (isRecord(toks, i)) .record else .block;
                    pending_match = false;
                }
                try groups.append(gpa, .{ .kind = kind, .scope_len = scope.items.len });
                try lambda_marks.append(gpa, std.math.maxInt(usize));
            },
            .rparen, .rbrack, .rbrace => {
                if (groups.items.len > 1) {
                    const closed = groups.pop().?;
                    scope.shrinkRetainingCapacity(closed.scope_len);
                    _ = lambda_marks.pop();
                }
            },
            .comma => {
                // A comma at the top (the arguments of a call, scanned as one run).
                if (lambda_marks.items.len == 0) continue;
                const mark = lambda_marks.items[lambda_marks.items.len - 1];
                if (mark != std.math.maxInt(usize)) {
                    scope.shrinkRetainingCapacity(mark);
                    lambda_marks.items[lambda_marks.items.len - 1] = std.math.maxInt(usize);
                }
            },
            .pipe => {
                if (!endsOperand(toks, src, i)) {
                    // Lambda parameters up to the closing `|` at this depth.
                    var j = i + 1;
                    var depth: usize = 0;
                    const mark = scope.items.len;
                    while (j < toks.len) : (j += 1) {
                        const pt = toks[j];
                        if (isOpen(pt.kind)) depth += 1;
                        if (isClose(pt.kind)) {
                            if (depth == 0) break;
                            depth -= 1;
                        }
                        if (pt.kind == .pipe and depth == 0) break;
                        if (pt.kind == .lower and !(toks[j - 1].kind == .dot) and !(j + 1 < toks.len and toks[j + 1].kind == .colon)) {
                            try scope.append(gpa, src[pt.start..pt.end]);
                            try bind(gpa, binders, src[pt.start..pt.end], pt.start);
                        }
                    }
                    if (lambda_marks.items.len == 0) try lambda_marks.append(gpa, std.math.maxInt(usize));
                    const lm = &lambda_marks.items[lambda_marks.items.len - 1];
                    if (lm.* == std.math.maxInt(usize)) lm.* = mark;
                    i = j;
                }
            },
            .lower => {
                if (std.mem.eql(u8, text, "match")) {
                    pending_match = true;
                    continue;
                }
                if (std.mem.eql(u8, text, "for")) {
                    // `for pat in`: names up to `in` are binders to the group end.
                    var j = i + 1;
                    while (j < toks.len and !(toks[j].kind == .lower and std.mem.eql(u8, src[toks[j].start..toks[j].end], "in"))) : (j += 1) {
                        // A record label (`{ model: x, .. }`) is not a binder.
                        if (toks[j].kind == .lower and !(j + 1 < toks.len and toks[j + 1].kind == .colon)) {
                            try scope.append(gpa, src[toks[j].start..toks[j].end]);
                            try bind(gpa, binders, src[toks[j].start..toks[j].end], toks[j].start);
                        }
                    }
                    i = j;
                    continue;
                }
                if (isKeyword(text)) continue;
                if (i > 0 and toks[i - 1].kind == .dot) continue; // field or method
                const next: ?Kind = if (i + 1 < toks.len) toks[i + 1].kind else null;
                // Record label `name:` (and a block annotation `name :`).
                if (next == .colon and (g.kind == .record or g.kind == .block)) continue;
                // Block statement `name = ...`: binder, visible after.
                if (next == .eq and g.kind == .block and (t.nl_before or t.semi or toks[i - 1].kind == .lbrace)) {
                    try scope.append(gpa, text);
                    try bind(gpa, binders, text, t.start);
                    i += 1;
                    continue;
                }
                if (inScope(scope.items, text)) continue;
                // A free use: collect `.field` chains, not `.method(`.
                var path: std.ArrayList([]const u8) = .empty;
                var j = i + 1;
                while (j + 1 < toks.len and toks[j].kind == .dot and toks[j].start == toks[j - 1].end and
                    toks[j + 1].kind == .lower and toks[j + 1].start == toks[j].end) : (j += 2)
                {
                    if (j + 2 < toks.len and toks[j + 2].kind == .lparen and toks[j + 2].start == toks[j + 1].end) break;
                    try path.append(gpa, src[toks[j + 1].start..toks[j + 1].end]);
                }
                const in_lambda = for (lambda_marks.items) |mark| {
                    if (mark != std.math.maxInt(usize)) break true;
                } else false;
                try uses.append(gpa, .{ .name = text, .start = t.start, .path = try path.toOwnedSlice(gpa), .effect = t.effect, .in_lambda = in_lambda });
            },
            else => {},
        }
    }
    return uses.toOwnedSlice(gpa);
}

/// The names a Roc pattern binds (`Loaded(title, { id, n: count }) as l`: `title`, `id`, `count`,
/// `l`), at their places: a lower-case name that is not a keyword, a field after a dot, a
/// record label (`n:`) or a name that starts with `_` (deliberately unused).
pub fn patternBinders(gpa: std.mem.Allocator, src: []const u8, toks: []const Tok) ![]Use {
    var out: std.ArrayList(Use) = .empty;
    for (toks, 0..) |t, j| {
        if (t.kind != .lower) continue;
        const name = src[t.start..t.end];
        if (isKeyword(name) or name[0] == '_') continue;
        if (j > 0 and toks[j - 1].kind == .dot) continue;
        if (j + 1 < toks.len and toks[j + 1].kind == .colon) continue;
        try out.append(gpa, .{ .name = name, .start = t.start, .path = &.{}, .effect = false });
    }
    return out.toOwnedSlice(gpa);
}

fn inScope(scope: []const []const u8, name: []const u8) bool {
    for (scope) |s| if (std.mem.eql(u8, s, name)) return true;
    return false;
}

/// `{` at `i` opens a record: `{}`, `{ ..r`, `{ a:`, `{ a,`, `{ a }`.
pub fn isRecord(toks: []const Tok, i: usize) bool {
    if (i + 1 >= toks.len) return true;
    const n = toks[i + 1];
    if (n.kind == .rbrace or n.kind == .dotdot) return true;
    if (n.kind == .lower and i + 2 < toks.len) {
        const k = toks[i + 2].kind;
        return k == .colon or k == .comma or k == .rbrace;
    }
    return false;
}

/// From an arm start at `i`, the index of the `=>` at this depth on the same
/// line, if there is one.
fn armPatternEnd(toks: []const Tok, i: usize) ?usize {
    var j = i;
    var depth: usize = 0;
    while (j < toks.len) : (j += 1) {
        const t = toks[j];
        if (j > i and t.nl_before and depth == 0) return null;
        if (isOpen(t.kind)) depth += 1;
        if (isClose(t.kind)) {
            if (depth == 0) return null;
            depth -= 1;
        }
        if (t.kind == .fat_arrow and depth == 0) return j;
    }
    return null;
}

/// Index of the first token of `kind` at depth 0, from `from`.
pub fn findTop(toks: []const Tok, from: usize, kind: Kind) ?usize {
    var depth: usize = 0;
    var j = from;
    while (j < toks.len) : (j += 1) {
        const t = toks[j];
        if (depth == 0 and t.kind == kind) return j;
        if (isOpen(t.kind)) depth += 1;
        if (isClose(t.kind) and depth > 0) depth -= 1;
    }
    return null;
}

/// Index of the closer matching the opener at `open`.
pub fn matching(toks: []const Tok, open: usize) ?usize {
    var depth: usize = 0;
    var j = open;
    while (j < toks.len) : (j += 1) {
        if (isOpen(toks[j].kind)) depth += 1;
        if (isClose(toks[j].kind)) {
            depth -= 1;
            if (depth == 0) return j;
        }
    }
    return null;
}

test "free names, paths, binders" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const g = arena.allocator();
    const cases = [_]struct { src: []const u8, want: []const u8 }{
        .{ .src = "todo.title", .want = "todo.title" },
        .{ .src = "todos.all(|t| t.done)", .want = "todos" },
        .{ .src = "visible(filter, todo)", .want = "visible filter todo" },
        .{ .src = "todos.map(|t| { ..t, done: event == \"true\" })", .want = "todos event" },
        .{ .src = "{ ..todo, editing: Bool.True, draft: todo.title }", .want = "todo todo.title" },
        .{ .src = "\"a ${x.y} b\"", .want = "x.y" },
        .{ .src = "{ a = f(x)\n a + y }", .want = "f x y" },
        .{ .src = "match v { Ok(n) => n + k\n Err(_) => 0 }", .want = "v k" },
        .{ .src = "{ name, age: n }", .want = "name n" },
        .{ .src = "Str.inspect(m.f).len()", .want = "m.f" },
        .{ .src = "if left(model) == 1 \" item left\" else \" items left\"", .want = "left model" },
        .{ .src = "f(|x| x, x)", .want = "f x" },
        .{ .src = "send!(x)", .want = "send! x" },
        // A label in a `for` pattern is not a binder.
        .{ .src = "{ for { m: x, .. } in xs { f(x) }\n m }", .want = "xs f m" },
        // A lambda ends with its arm: a comma after a later arm does not go back to it.
        .{ .src = "match k { A(x, z) => |y| x + y + z\n B => b,\n C => |y| y + c,\n}", .want = "k b c" },
    };
    for (cases) |c| {
        var ep: u32 = 0;
        const toks = try lexAll(g, c.src, 0, c.src.len, &ep);
        const uses = try freeUses(g, c.src, toks);
        var out: std.ArrayList(u8) = .empty;
        for (uses, 0..) |u, k| {
            if (k > 0) try out.append(g, ' ');
            try out.appendSlice(g, u.name);
            for (u.path) |p| {
                try out.append(g, '.');
                try out.appendSlice(g, p);
            }
        }
        try std.testing.expectEqualStrings(c.want, out.items);
    }
}

test "expression end in a template" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "{if x \"}\" else { a: 1 }.a} rest";
    var ep: u32 = 0;
    const r = try lexUntilCloser(arena.allocator(), src, 1, src.len, &ep);
    try std.testing.expectEqual(@as(u32, 25), r.end);
}

test "lex: a multi-line string line is one piece, its `${...}` is code (PU2)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "x = f(\n\t\\\\the limit of it's ${limit} \"q\"\n\t\\\\hidden\n)";
    var ep: u32 = 0;
    const toks = try lexAll(a, src, 0, src.len, &ep);
    const us = try freeUses(a, src, toks);
    var names: std.ArrayList(u8) = .empty;
    for (us) |u| {
        try names.appendSlice(a, u.name);
        try names.append(a, ' ');
    }
    try std.testing.expectEqualStrings("x f limit ", names.items);
    // The first piece of each line starts at its `\\`.
    var lines: usize = 0;
    for (toks) |t| if (t.kind == .str and src[t.start] == '\\') {
        lines += 1;
    };
    try std.testing.expectEqual(@as(usize, 2), lines);
}
