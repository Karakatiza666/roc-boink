//! P1 split, P2 markup, P3 script scan (docs/TEMPLATES_DESIGN.md 5.1, 5.2).

const std = @import("std");
const lex = @import("lex.zig");
const diagm = @import("diag.zig");
const Diag = diagm.Diag;
const schemam = @import("schema.zig");
const gen = @import("gen.zig");

pub const Span = struct {
    start: u32,
    end: u32,
    pub fn text(s: Span, src: []const u8) []const u8 {
        return src[s.start..s.end];
    }
};

/// An expression of the template: its span (no braces) and its tokens.
pub const Expr = struct {
    span: Span,
    toks: []lex.Tok,
};

pub const Node = union(enum) {
    element: Element,
    text: Span, // raw static text, entities not decoded
    expr: Expr, // {e}
    if_: If,
    each: Each,
    key: Key,
    const_: Const,
    snippet: Snippet,
    render: Render,
    await_: Await,
    match_: Match,
};

pub const Element = struct {
    tag: Span,
    attrs: []Attr,
    kids: []Node,
    open: u32, // offset of `<`
    /// LD5: `{@load ...}`, and the mount node of a load (docs/LOAD_DESIGN.md 2.6, 5.2), which the
    /// load pass (`loads.zig`) writes as an element `<boink:load>` with no attributes.
    load: ?*const Load = null,
    /// The host element of a function component (jsfile.zig): its `onjs` writes these binds.
    sends: ?Sends = null,

    pub const Sends = struct { file: []const u8, binds: []const Attr };
};

pub const Arm = struct { cond: Expr, body: []Node };
pub const If = struct { arms: []Arm, else_: ?[]Node, open: u32 };
pub const Each = struct {
    src: Expr,
    /// The item name, or the span of the whole pattern (`(id, u)`, `{ name }`) when `pat` is set.
    item: Span,
    /// IT1: a tuple or record pattern after `as`; null: a plain name.
    pat: ?Expr = null,
    index: ?Span,
    key: ?Expr,
    body: []Node,
    else_: ?[]Node,
    open: u32, // offset of `{#each`
    tag_end: u32, // offset after the closing `}` of the block tag
    select: ?Expr, // `select={path}`: the field that holds the selected key
    /// `lazy` or `lazy={{ initial: 100 }}` (WN2): the each mounts only the rows in view.
    lazy: ?LazyOpt = null,
    /// `onrange={|r| ...}` (WN2): the handler of the rows in view of a lazy each, as an `on` attribute
    /// of `range` (`param` the name between the bars).
    onrange: ?Attr = null,
};
/// The `lazy` option of an `{#each}` header: where its word is, and the record of its options
/// (the tokens between the inner braces of `lazy={{{{...}}}}`, null for the bare word).
pub const LazyOpt = struct { at: u32, fields: ?Expr = null };
pub const Key = struct { e: Expr, as_: ?Span, body: []Node, open: u32 };
/// `{#snippet name(a, b)}...{/snippet}`: expanded at each `{@render name(...)}`.
/// `types[k]`: the Roc type after `:` of parameter `k` (`r : Row`), or null (P3a, TS1).
pub const Snippet = struct { name: Span, params: []Span, types: []const ?Span = &.{}, body: []Node, open: u32 };
/// `{@render e}`: a snippet call `name(args)`, or a plain Roc view `M.view` (`at path`). In a
/// component, `name(args)` that is not a snippet of the template is a slot: content that the
/// use gives (`children` for the content between the tags, else a `{#snippet name(...)}` at the
/// use); the slot is required: a use must give it content. `{#render name(args)}{:else}...{/render}`:
/// an optional slot with a fallback, rendered when the use gives no content for it (`fallback` is
/// the body after `{:else}`; null for `{@render}`).
/// `key`: the option `key={k}` of the value form (`{@render e key={k}}`), null when not given.
pub const Render = struct { e: Expr, open: u32, fallback: ?[]Node = null, key: ?Expr = null };
/// `load`: the state of `{@load row = member(id)}` (LD5), which the load pass writes.
pub const Const = struct { name: Span, e: Expr, open: u32, load: bool = false };
/// LD5 (docs/LOAD_DESIGN.md 2.6, 5.2). From the parser: `{@load user, team}` with `e` the text
/// after `load`. From the load pass: one mount, `e` the call of the load function
/// (`boink_load_user(model)`) and `cache` the place of its cache (`users`, `root.users`).
pub const Load = struct { e: Expr, open: u32, cache: ?Expr = null };
/// `{#await t}...{:then v}...{:catch e}...{/await}`, or `{#await t then v}...{/await}`
/// (docs/BOINK_TASK_WRITES.md 4.1, step AW3). `pending` is the body before `{:then}` or
/// `{:catch}` (empty in the short form, whose body is the `then` part).
pub const Await = struct {
    task: Expr,
    key: ?Expr, // `key={e}`
    /// `delay={ms}` (RT14): the pending part waits `ms` and then stays at least `ms`.
    delay: ?Expr = null,
    pending: []Node,
    then_: ?AwaitPart,
    catch_: ?AwaitPart,
    short: bool, // `{#await t then v}`
    open: u32, // offset of `{#await`
    tag_end: u32, // offset after the closing `}` of the block tag
};
/// A `{:then v}` or `{:catch e}` part: its value's name (null for `{:then}` alone), body, place.
pub const AwaitPart = struct { name: ?Span, body: []Node, at: u32 };
/// `{#match e}{:case Pat if guard}...{/match}` (JF5): a Roc `match` on `e`, a case per pattern.
/// `load`: LD6, a match that the load pass wrote for an `{#await}` on a load: the write of its
/// cache for MATCH WRITE (`users = user.update(|v| ...)`).
pub const Match = struct { e: Expr, cases: []Case, open: u32, load: ?[]const u8 = null };
/// A `{:case}` of a match: its pattern, its guard (after a top-level `if`), its body, its place.
/// `scope_at`: LD5, a case that the load pass wrote for an `{#await}`: the place in the source
/// where the names of the case are in scope (`scope.scopeAt` walks the source).
pub const Case = struct { pat: Expr, guard: ?Expr, body: []Node, at: u32, scope_at: ?u32 = null };

/// The grammar form of an attribute name (docs/BOINK_SCHEMA.md 2.1). The parser knows no
/// directive name: gen gives a meaning to each prefix.
pub const Form = enum {
    plain, // `name`
    on, // `on<ev>` (built in): `onclick`, `on` alone
    directive, // `prefix:arg`
};

pub const Part = union(enum) { text: Span, expr: Expr };
pub const Value = union(enum) {
    none,
    text: Span, // raw, entities not decoded
    expr: Expr,
    mixed: []Part,
};

pub const Attr = struct {
    name: Span, // the whole name (`class:completed`, `onkeydown|shape`)
    form: Form,
    prefix: []const u8, // `class` of `class:completed`, `on` of `onkeydown`; empty for a plain name
    arg: Span, // `completed` of `class:completed`, `keydown` of `onkeydown`; a plain name without its modifiers
    mods: []Span, // the words after each `|` (`shape` of `onkeydown|shape`), without the bar
    value: Value,
    /// A handler's parameter (form `on`, docs/TEMPLATES_DESIGN.md 4.5): the name between
    /// the bars of `{|e| ...}`, or `_`. Then `value.expr` is the body after the bars. Null when
    /// the braces do not start with `|name|` (gen reports it); always null for another form.
    param: ?Span = null,
    /// The handler's `Ctx` parameter (4.5.1): the second name of `{|e, ctx| ...}`, or null.
    ctx: ?Span = null,
};

/// The parameters at the start of a handler's braces: `|e|`, `|_|` or `|e, ctx|` (spaces
/// allowed), from `start` to `end` of `src`. `name` is the first name's span, `ctx` the
/// second's (the handler's `Ctx`, 4.5.1), `body` the offset after the closing bar. Null when
/// the text does not start with one or two names between two bars. On text, not tokens, so
/// the language server reads it the same way as you type.
pub const Param = struct { name: Span, ctx: ?Span = null, body: u32 };

fn paramName(src: []const u8, p: *usize, end: usize) ?Span {
    while (p.* < end and (src[p.*] == ' ' or src[p.*] == '\t')) p.* += 1;
    const ns = p.*;
    if (p.* >= end or !(std.ascii.isLower(src[p.*]) or src[p.*] == '_')) return null;
    while (p.* < end and (std.ascii.isAlphanumeric(src[p.*]) or src[p.*] == '_')) p.* += 1;
    const ne = p.*;
    while (p.* < end and (src[p.*] == ' ' or src[p.*] == '\t')) p.* += 1;
    return .{ .start = @intCast(ns), .end = @intCast(ne) };
}

pub fn handlerParam(src: []const u8, start: usize, end: usize) ?Param {
    var p = start;
    while (p < end and std.ascii.isWhitespace(src[p])) p += 1;
    if (p >= end or src[p] != '|') return null;
    p += 1;
    const name = paramName(src, &p, end) orelse return null;
    var ctx: ?Span = null;
    if (p < end and src[p] == ',') {
        p += 1;
        ctx = paramName(src, &p, end) orelse return null;
    }
    if (p >= end or src[p] != '|') return null;
    return .{ .name = name, .ctx = ctx, .body = @intCast(p + 1) };
}

pub const Script = struct {
    body: Span, // between `>` and `</script>`
    module: bool,
    /// The word of a public script's tag (`public`), for messages.
    word: []const u8 = "public",
    /// The record type of the fields: `model="Name"`, else `Model`; in a component (which
    /// takes no `model=`) `Binds`, its bindable props (CB1).
    model: []const u8,
    component: bool,
};

pub const File = struct {
    scripts: []Script,
    nodes: []Node,
};

pub const Parser = struct {
    src: []const u8,
    gpa: std.mem.Allocator,
    diag: *Diag,
    /// The void and raw elements come from the frontend schema (the target's).
    schema: *const schemam.Schema = &schemam.html,
    p: usize = 0,
    scripts: std.ArrayList(Script) = .empty,
    /// Report INDENTATION. The language server reads the names of a script while a line is typed.
    check_indent: bool = true,

    fn fail(ps: *Parser, pos: usize, title: []const u8, comptime fmt: []const u8, args: anytype) error{ Reported, OutOfMemory } {
        return ps.diag.report(pos, title, fmt, args);
    }

    fn startsWith(ps: *Parser, s: []const u8) bool {
        return std.mem.startsWith(u8, ps.src[ps.p..], s);
    }

    pub fn parseFile(ps: *Parser) !File {
        const nodes = try ps.nodesUntil(.root);
        return .{ .scripts = try ps.scripts.toOwnedSlice(ps.gpa), .nodes = nodes };
    }

    const Stop = union(enum) { root, element: []const u8, block };

    /// Nodes up to the end (root), `</tag>` (element) or a `{:` / `{/` tag (block).
    fn nodesUntil(ps: *Parser, stop: Stop) error{ Reported, OutOfMemory }![]Node {
        var out: std.ArrayList(Node) = .empty;
        const src = ps.src;
        while (ps.p < src.len) {
            if (ps.startsWith("<!--")) {
                const e = std.mem.indexOfPos(u8, src, ps.p, "-->") orelse return ps.fail(ps.p, "UNCLOSED COMMENT", "This comment has no `-->`.", .{});
                ps.p = e + 3;
            } else if (ps.startsWith("</")) {
                const start = ps.p;
                const name_start = ps.p + 2;
                var q = name_start;
                while (q < src.len and src[q] != '>' and !std.ascii.isWhitespace(src[q])) q += 1;
                const name = src[name_start..q];
                switch (stop) {
                    .element => |tag| {
                        if (!std.mem.eql(u8, tag, name))
                            return ps.fail(start, "TAG MISMATCH", "`</{s}>` is here, but `<{s}>` from {f} has no `</{s}>`.", .{ name, tag, ps.diag.loc(ps.diag.open_hint), tag });
                        while (q < src.len and src[q] != '>') q += 1;
                        ps.p = q + 1;
                        return out.toOwnedSlice(ps.gpa);
                    },
                    else => return ps.fail(start, "UNEXPECTED CLOSING TAG", "`</{s}>` has no open `<{s}>` in this block.", .{ name, name }),
                }
            } else if (ps.startsWith("<script") and !ps.rawScript(stop)) {
                if (stop != .root) return ps.fail(ps.p, "SCRIPT", "A `<script>` goes at the top level of the file.", .{});
                try ps.script();
            } else if (src[ps.p] == '<' and ps.p + 1 < src.len and std.ascii.isAlphabetic(src[ps.p + 1])) {
                try out.append(ps.gpa, .{ .element = try ps.element() });
            } else if (src[ps.p] == '{') {
                if (ps.p + 1 < src.len and (src[ps.p + 1] == ':' or src[ps.p + 1] == '/')) {
                    if (stop != .block) {
                        const what = if (src[ps.p + 1] == ':') "`{:...}` outside a block" else "a block close with no open block";
                        return ps.fail(ps.p, "BLOCK MISMATCH", "This is {s}.", .{what});
                    }
                    return out.toOwnedSlice(ps.gpa);
                } else if (ps.p + 1 < src.len and src[ps.p + 1] == '#') {
                    try out.append(ps.gpa, try ps.block());
                } else if (ps.p + 1 < src.len and src[ps.p + 1] == '@') {
                    try out.append(ps.gpa, try ps.atTag());
                } else {
                    const e = try ps.hole(ps.p + 1);
                    try out.append(ps.gpa, .{ .expr = e });
                }
            } else if (src[ps.p] == '<') {
                // Not a tag, a closing tag or a comment: in HTML a bare `<` in text is an error.
                return ps.fail(ps.p, "BARE <", "A `<` in text starts a tag here: write `&lt;` for the character.", .{});
            } else {
                const start = ps.p;
                while (ps.p < src.len and src[ps.p] != '<' and src[ps.p] != '{') ps.p += 1;
                try out.append(ps.gpa, .{ .text = .{ .start = @intCast(start), .end = @intCast(ps.p) } });
            }
        }
        switch (stop) {
            .root => return out.toOwnedSlice(ps.gpa),
            .element => |tag| return ps.fail(ps.diag.open_hint, "UNCLOSED TAG", "`<{s}>` has no `</{s}>`.", .{ tag, tag }),
            .block => return ps.fail(ps.diag.open_hint, "UNCLOSED BLOCK", "This block has no close.", .{}),
        }
    }

    /// `{e}` from `start` (after `{`): the expression up to its unbalanced `}`.
    fn hole(ps: *Parser, start: usize) !Expr {
        const e = try ps.exprTo(start, '}');
        // The span is trimmed: white space (a new line) may stand before the `}`.
        var q: usize = e.span.end;
        while (ps.src[q] != '}') q += 1;
        ps.p = q + 1;
        return e;
    }

    fn exprTo(ps: *Parser, start: usize, closer: u8) !Expr {
        var ep: u32 = 0;
        const r = lex.lexUntilCloser(ps.gpa, ps.src, start, ps.src.len, &ep) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.UnclosedString => return ps.fail(ep, "UNCLOSED STRING", "This string has no closing quote.", .{}),
            else => return ps.fail(start - 1, "UNCLOSED EXPRESSION", "This expression has no closing `{c}`.", .{closer}),
        };
        if (r.end >= ps.src.len or ps.src[r.end] != closer)
            return ps.fail(if (r.end < ps.src.len) r.end else start - 1, "UNBALANCED EXPRESSION", "Expected `{c}` here.", .{closer});
        const s = trimSpan(ps.src, start, r.end);
        if (s.start == s.end) return ps.fail(start - 1, "EMPTY EXPRESSION", "There is no expression in these braces.", .{});
        return .{ .span = s, .toks = r.toks };
    }

    /// `<script module>` (SCRIPT_MODULE_DESIGN 6): the old word. In a plugin's output, the
    /// text that no run of its map covers is the plugin's own.
    fn oldWord(ps: *Parser, at: usize) error{ Reported, OutOfMemory } {
        if (ps.diag.up) |up| {
            const lc = diagm.lineCol(ps.src, ps.diag.origin(at));
            if (up.map.run(lc.line, lc.col) == null)
                return ps.fail(at, "SCRIPT", "The plugin `{s}` writes `<script module>`: it must write `<script public>`.", .{up.plugin});
        }
        return ps.fail(at, "SCRIPT", "`<script module>` is `<script public>` now: run `boink migrate`.", .{});
    }

    fn script(ps: *Parser) !void {
        const src = ps.src;
        const open = ps.p;
        const gt = std.mem.indexOfScalarPos(u8, src, ps.p, '>') orelse return ps.fail(open, "UNCLOSED TAG", "`<script` has no `>`.", .{});
        const attrs = src[ps.p + 7 .. gt];
        var module = false;
        const tag_word: []const u8 = "public";
        var model: ?[]const u8 = null;
        var lang_ok = false;
        var component = false;
        var it = std.mem.tokenizeAny(u8, attrs, " \t\r\n");
        while (it.next()) |a| {
            if (std.mem.eql(u8, a, "public")) {
                module = true;
            } else if (std.mem.eql(u8, a, "module")) {
                return ps.oldWord(@intFromPtr(a.ptr) - @intFromPtr(src.ptr));
            } else if (std.mem.eql(u8, a, "component")) component = true else if (std.mem.eql(u8, a, "lang=\"roc\"")) lang_ok = true else if (std.mem.startsWith(u8, a, "model=\"") and a.len > 8) model = a[7 .. a.len - 1] else return ps.fail(open, "SCRIPT", "Unknown attribute `{s}`: a script takes `lang=\"roc\"`, `public`, `component` and `model=\"Name\"`.", .{a});
        }
        if (!lang_ok) return ps.fail(open, "SCRIPT", "A script needs `lang=\"roc\"`.", .{});
        if (module and component) return ps.fail(open, "SCRIPT", "`component` on a `<script {s}>`: it goes on the normal script. Use two blocks, `<script lang=\"roc\" component>` and `<script {s} lang=\"roc\">`.", .{ tag_word, tag_word });
        // CB1: a component keeps no state; its bindable props are the record `Binds`.
        if (component) if (model) |m| return ps.fail(open, "COMPONENT", "`model=\"{s}\"` on a component script: a component has no model. Declare its bindable props in `Binds : {{ ... }}` and read and write them by name.", .{m});
        const end = std.mem.indexOfPos(u8, src, gt, "</script>") orelse return ps.fail(open, "UNCLOSED TAG", "`<script>` has no `</script>`.", .{});
        if (ps.check_indent) try ps.checkIndent(.{ .start = @intCast(gt + 1), .end = @intCast(end) });
        for (ps.scripts.items) |s| if (s.module == module)
            return ps.fail(open, "SCRIPT", "A second `<script{s}{s}>`: one of each kind.", .{ if (module) " " else "", if (module) tag_word else "" });
        try ps.scripts.append(ps.gpa, .{ .body = .{ .start = @intCast(gt + 1), .end = @intCast(end) }, .module = module, .word = tag_word, .model = model orelse if (component) "Binds" else "Model", .component = component });
        ps.p = end + "</script>".len;
    }

    /// Each definition of a script has the indentation of the first one, and the other lines
    /// outside brackets start with it. A script that does not lex is Roc's to report.
    fn checkIndent(ps: *Parser, body: Span) !void {
        const src = ps.src;
        const first = indentOf(src, body) orelse return;
        var ep: u32 = 0;
        const toks = lex.lexAll(ps.gpa, src, body.start, body.end, &ep) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return,
        };
        var depth: usize = 0;
        for (toks) |t| {
            const at_depth = depth;
            switch (t.kind) {
                .lparen, .lbrack, .lbrace => depth += 1,
                .rparen, .rbrack, .rbrace => depth -= 1,
                else => {},
            }
            // A line of a multi-line string goes where the user likes.
            if (at_depth > 0 or t.start < first.end or src[t.start] == '\\') continue;
            const indent = src[lineStart(src, t.start)..t.start];
            if (!isBlank(indent)) continue;
            const base = first.text(src);
            const fits = if (gen.Gen.col0(src, t.start, body.end) == .body) std.mem.startsWith(u8, indent, base) else std.mem.eql(u8, indent, base);
            if (fits) continue;
            const want = try indentName(ps.gpa, base);
            const line = try countOf(ps.gpa, diagm.lineCol(src, first.end).line, "");
            return ps.diag.report(t.start, "INDENTATION", "{s}", .{try std.mem.concat(ps.gpa, u8, &.{ "This line starts with ", try indentName(ps.gpa, indent), ", but the first definition of the script (line ", line, ") starts with ", want, ". Give every definition of a script the same indentation: start this line with ", want, "." })});
        }
    }

    fn element(ps: *Parser) !Element {
        const src = ps.src;
        const open = ps.p;
        var q = ps.p + 1;
        while (q < src.len and schemam.isTagChar(src[q])) q += 1;
        const tag: Span = .{ .start = @intCast(ps.p + 1), .end = @intCast(q) };
        ps.p = q;
        var attrs: std.ArrayList(Attr) = .empty;
        var self_close = false;
        while (true) {
            while (ps.p < src.len and std.ascii.isWhitespace(src[ps.p])) ps.p += 1;
            if (ps.p >= src.len) return ps.fail(open, "UNCLOSED TAG", "This tag has no `>`.", .{});
            if (ps.startsWith("/>")) {
                self_close = true;
                ps.p += 2;
                break;
            }
            if (src[ps.p] == '>') {
                ps.p += 1;
                break;
            }
            try attrs.append(ps.gpa, try ps.attr());
        }
        const tag_text = tag.text(src);
        var kids: []Node = &.{};
        if (!self_close and ps.schema.isRawContent(tag_text)) {
            kids = try ps.rawContent(open, tag_text);
        } else if (!self_close and !ps.schema.isVoid(tag_text)) {
            const saved = ps.diag.open_hint;
            ps.diag.open_hint = @intCast(open);
            kids = try ps.nodesUntil(.{ .element = tag_text });
            ps.diag.open_hint = saved;
        }
        return .{ .tag = tag, .attrs = try attrs.toOwnedSlice(ps.gpa), .kids = kids, .open = @intCast(open) };
    }

    /// The contents of a raw-content element (the schema's `raw_content`): one text node up
    /// to `</tag>`, with no holes and no markup. `ps.p` goes after the end tag.
    fn rawContent(ps: *Parser, open: usize, tag: []const u8) ![]Node {
        const src = ps.src;
        var q = ps.p;
        const end = while (std.mem.indexOfPos(u8, src, q, "</")) |e| {
            const n = e + 2 + tag.len;
            if (std.mem.startsWith(u8, src[e + 2 ..], tag) and n < src.len and (src[n] == '>' or std.ascii.isWhitespace(src[n]))) break e;
            q = e + 2;
        } else return ps.fail(open, "UNCLOSED TAG", "`<{s}>` has no `</{s}>`.", .{ tag, tag });
        const start = ps.p;
        const gt = std.mem.indexOfScalarPos(u8, src, end, '>') orelse return ps.fail(end, "UNCLOSED TAG", "`</{s}` has no `>`.", .{tag});
        ps.p = gt + 1;
        if (end == start) return &.{};
        const kids = try ps.gpa.alloc(Node, 1);
        kids[0] = .{ .text = .{ .start = @intCast(start), .end = @intCast(end) } };
        return kids;
    }

    /// A `<script` in an element, with no `lang="roc"`, is markup when the schema has
    /// `script` in `raw_content`. A top-level `<script>` is always Roc.
    fn rawScript(ps: *Parser, stop: Stop) bool {
        if (stop == .root or !ps.schema.isRawContent("script")) return false;
        const n = ps.p + "<script".len;
        if (n >= ps.src.len or !(ps.src[n] == '>' or ps.src[n] == '/' or std.ascii.isWhitespace(ps.src[n]))) return false;
        const gt = std.mem.indexOfScalarPos(u8, ps.src, n, '>') orelse return false;
        return std.mem.indexOf(u8, ps.src[n..gt], "lang=\"roc\"") == null;
    }

    fn attr(ps: *Parser) !Attr {
        const src = ps.src;
        const start = ps.p;
        while (ps.p < src.len and !std.ascii.isWhitespace(src[ps.p]) and src[ps.p] != '=' and src[ps.p] != '>' and !ps.startsWith("/>")) ps.p += 1;
        const name: Span = .{ .start = @intCast(start), .end = @intCast(ps.p) };
        if (name.start == name.end) return ps.fail(start, "ATTRIBUTE", "Expected an attribute name here.", .{});
        try ps.checkAttrName(name);
        var value: Value = .none;
        if (ps.p < src.len and src[ps.p] == '=') {
            ps.p += 1;
            if (ps.p >= src.len) return ps.fail(start, "ATTRIBUTE", "This attribute has no value.", .{});
            const c = src[ps.p];
            if (c == '{') {
                value = .{ .expr = try ps.hole(ps.p + 1) };
            } else if (c == '"' or c == '\'') {
                const q0 = ps.p + 1;
                var parts: std.ArrayList(Part) = .empty;
                var q = q0;
                var piece = q0;
                while (q < src.len and src[q] != c) {
                    if (src[q] == '{') {
                        if (q > piece) try parts.append(ps.gpa, .{ .text = .{ .start = @intCast(piece), .end = @intCast(q) } });
                        const e = try ps.exprTo(q + 1, '}');
                        try parts.append(ps.gpa, .{ .expr = e });
                        q = e.span.end;
                        while (src[q] != '}') q += 1;
                        q += 1;
                        piece = q;
                    } else q += 1;
                }
                if (q >= src.len) return ps.fail(start, "ATTRIBUTE", "This attribute value has no closing quote.", .{});
                if (q > piece) try parts.append(ps.gpa, .{ .text = .{ .start = @intCast(piece), .end = @intCast(q) } });
                ps.p = q + 1;
                if (parts.items.len == 0) {
                    value = .{ .text = .{ .start = @intCast(q0), .end = @intCast(q0) } };
                } else if (parts.items.len == 1 and parts.items[0] == .text) {
                    value = .{ .text = parts.items[0].text };
                } else if (parts.items.len == 1) {
                    value = .{ .expr = parts.items[0].expr };
                } else value = .{ .mixed = try parts.toOwnedSlice(ps.gpa) };
            } else {
                const q0 = ps.p;
                while (ps.p < src.len and !std.ascii.isWhitespace(src[ps.p]) and src[ps.p] != '>' and !ps.startsWith("/>")) ps.p += 1;
                value = .{ .text = .{ .start = @intCast(q0), .end = @intCast(ps.p) } };
            }
        }
        const n = splitName(name, src);
        var param: ?Span = null;
        var ctx: ?Span = null;
        if (n.form == .on and value == .expr) {
            const e = value.expr;
            if (handlerParam(src, e.span.start, e.span.end)) |hp| {
                param = hp.name;
                ctx = hp.ctx;
                var k: usize = 0;
                while (k < e.toks.len and e.toks[k].start < hp.body) k += 1;
                value = .{ .expr = .{ .span = trimSpan(src, hp.body, e.span.end), .toks = e.toks[k..] } };
            }
        }
        return .{ .name = name, .form = n.form, .prefix = n.prefix, .arg = n.arg, .mods = try n.mods(ps.gpa, src), .value = value, .param = param, .ctx = ctx };
    }

    /// XS1: an attribute name is text in the HTML attribute-name grammar: no white space, no
    /// control character, none of `"`, `'`, `<`, `>`, `/`, `=` (the name rule agreed with the
    /// engine, XS1 (f)), and no `{` or `}`: boink has no spread, shorthand or computed name, so
    /// `<p {v}>`, `<p {...v}>` and `{n}={v}` are errors, not a literal name.
    /// The argument of `class:` is a class name, not an attribute name, so it takes `/`
    /// (Tailwind's `class:w-1/2`).
    fn checkAttrName(ps: *Parser, name: Span) !void {
        const text = name.text(ps.src);
        if (text[0] == '{') return ps.fail(name.start, "ATTRIBUTE NAME", "`{s}`: an attribute name is text, not an expression in braces. boink has no spread (`{{...v}}`), shorthand (`{{v}}`) or computed name (`{{n}}={{v}}`): write the name and the value, `title={{v}}`.", .{text});
        const is_class = std.mem.startsWith(u8, text, "class:");
        for (text, 0..) |c, k| {
            const bad = c < 0x20 or c == 0x7f or c == '"' or c == '\'' or c == '<' or (c == '/' and !is_class) or c == '{' or c == '}';
            if (!bad) continue;
            const shown = if (c < 0x20 or c == 0x7f) try std.fmt.allocPrint(ps.gpa, "U+{X:0>4}", .{c}) else try std.fmt.allocPrint(ps.gpa, "`{c}`", .{c});
            return ps.fail(name.start + k, "ATTRIBUTE NAME", "`{s}`: an attribute name has no {s}. HTML attribute names have no white space, control characters, `\"`, `'`, `<`, `>`, `/` or `=`, and boink names no `{{` or `}}`: write the name in letters, digits, `-`, `_`, `:` and `.`.", .{ text, shown });
        }
    }

    /// `prefix:arg|mod|mod` or `on<ev>|mod` or `name|mod`: grammar only, no name is known.
    /// The modifiers and their checks are gen's (gen.zig `checkMods`).
    fn splitName(name: Span, src: []const u8) struct {
        form: Form,
        prefix: []const u8,
        arg: Span,
        bars: Span, // `|a|b`, empty when there is no `|`
        fn mods(n: @This(), gpa: std.mem.Allocator, s: []const u8) ![]Span {
            if (n.bars.start == n.bars.end) return &.{};
            var out: std.ArrayList(Span) = .empty;
            var p = n.bars.start + 1;
            while (true) {
                const e: u32 = if (std.mem.indexOfScalarPos(u8, s[0..n.bars.end], p, '|')) |q| @intCast(q) else n.bars.end;
                try out.append(gpa, .{ .start = p, .end = e });
                if (e == n.bars.end) break;
                p = e + 1;
            }
            return out.toOwnedSlice(gpa);
        }
    } {
        const full = name.text(src);
        const bar: u32 = @intCast(std.mem.indexOfScalar(u8, full, '|') orelse full.len);
        const head = full[0..bar];
        const bars: Span = .{ .start = name.start + bar, .end = name.end };
        // `on` + a lower-case letter, or `on` alone (the handler of a `<boink:...>` subscription).
        if (std.mem.startsWith(u8, head, "on") and (head.len == 2 or std.ascii.isLower(head[2])))
            return .{ .form = .on, .prefix = head[0..2], .arg = .{ .start = name.start + 2, .end = name.start + bar }, .bars = bars };
        if (std.mem.indexOfScalar(u8, head, ':')) |c|
            return .{ .form = .directive, .prefix = head[0..c], .arg = .{ .start = name.start + @as(u32, @intCast(c)) + 1, .end = name.start + bar }, .bars = bars };
        return .{ .form = .plain, .prefix = "", .arg = .{ .start = name.start, .end = name.start + bar }, .bars = bars };
    }

    /// The word after `{#`, `{:`, `{/`, `{@` at `ps.p`, with `ps.p` moved past it.
    fn word(ps: *Parser) []const u8 {
        const s = ps.p + 2;
        var q = s;
        while (q < ps.src.len and std.ascii.isAlphabetic(ps.src[q])) q += 1;
        ps.p = q;
        return ps.src[s..q];
    }

    fn expectClose(ps: *Parser, what: []const u8) !void {
        while (ps.p < ps.src.len and std.ascii.isWhitespace(ps.src[ps.p])) ps.p += 1;
        if (ps.p >= ps.src.len or ps.src[ps.p] != '}') return ps.fail(ps.p, "BLOCK TAG", "Expected `}}` to end `{s}`.", .{what});
        ps.p += 1;
    }

    /// At a `{:` or `{/` tag: its word. Leaves `ps.p` at the tag.
    fn peekTag(ps: *Parser) struct { sym: u8, word: []const u8, at: usize } {
        const at = ps.p;
        const sym = ps.src[ps.p + 1];
        const w = ps.word();
        ps.p = at;
        return .{ .sym = sym, .word = w, .at = at };
    }

    fn closeBlock(ps: *Parser, name: []const u8, open: usize) !void {
        const t = ps.peekTag();
        if (t.sym != '/' or !std.mem.eql(u8, t.word, name))
            return ps.fail(t.at, "BLOCK MISMATCH", "`{{{c}{s}}}` where `{{/{s}}}` should close `{{#{s}}}` from {f}.", .{ t.sym, t.word, name, name, ps.diag.loc(open) });
        _ = ps.word();
        try ps.expectClose(name);
    }

    /// IT1: the pattern after `as` binds every item, so it holds names, `_`, tuples and
    /// records, nested (`(id, u)`, `{ name, age: years, .. }`). A tag, a list, a literal, an
    /// alternative or `as` can fail to match: `EACH PATTERN`.
    fn checkEachPattern(ps: *Parser, toks: []const lex.Tok) error{ Reported, OutOfMemory }!void {
        for (toks) |t| {
            const refutable = switch (t.kind) {
                .lower => std.mem.eql(u8, ps.src[t.start..t.end], "as"),
                .comma, .colon, .lparen, .rparen, .lbrace, .rbrace, .dotdot => false,
                else => true,
            };
            if (refutable) return ps.fail(t.start, "EACH PATTERN", "`{s}` in the pattern of `{{#each}}`: an each binds every item, so its pattern is a name, a tuple `(id, u)` or a record `{{ id, name }}`, nested, and cannot fail to match. Use a name and a `match` in the body, or filter the source: `{{#each xs.keep_if(f).iter() as (a, b) (a)}}`.", .{ps.src[t.start..t.end]});
        }
    }

    fn block(ps: *Parser) error{ Reported, OutOfMemory }!Node {
        const open = ps.p;
        const w = ps.word();
        const saved = ps.diag.open_hint;
        ps.diag.open_hint = @intCast(open);
        defer ps.diag.open_hint = saved;
        if (std.mem.eql(u8, w, "if")) {
            var arms: std.ArrayList(Arm) = .empty;
            var cond = try ps.hole(ps.p);
            var else_: ?[]Node = null;
            while (true) {
                const body = try ps.nodesUntil(.block);
                try arms.append(ps.gpa, .{ .cond = cond, .body = body });
                const t = ps.peekTag();
                if (t.sym == ':' and std.mem.eql(u8, t.word, "else")) {
                    _ = ps.word();
                    var q = ps.p;
                    while (q < ps.src.len and (ps.src[q] == ' ' or ps.src[q] == '\t')) q += 1;
                    if (std.mem.startsWith(u8, ps.src[q..], "if ")) {
                        cond = try ps.hole(q + 2);
                        continue;
                    }
                    try ps.expectClose("{:else}");
                    else_ = try ps.nodesUntil(.block);
                }
                try ps.closeBlock("if", open);
                break;
            }
            return .{ .if_ = .{ .arms = try arms.toOwnedSlice(ps.gpa), .else_ = else_, .open = @intCast(open) } };
        } else if (std.mem.eql(u8, w, "each")) {
            // {#each SRC as NAME[, I] (KEY)}
            const whole = try ps.exprTo(ps.p, '}');
            // The span is trimmed: white space (a new line) may stand before the `}`.
            const tag_end: u32 = @intCast(std.mem.indexOfScalarPos(u8, ps.src, whole.span.end, '}').?);
            var as_i: ?usize = null;
            for (whole.toks, 0..) |t, k| {
                if (t.kind == .lower and std.mem.eql(u8, ps.src[t.start..t.end], "as") and depthAt(whole.toks, k) == 0) {
                    as_i = k;
                    break;
                }
            }
            const ai = as_i orelse return ps.fail(open, "EACH", "`{{#each}}` needs `as`: `{{#each todos as todo (todo.id)}}`.", .{});
            if (ai == 0) return ps.fail(open, "EACH", "`{{#each}}` has no list before `as`.", .{});
            const src_toks = whole.toks[0..ai];
            const src_e: Expr = .{ .span = trimSpan(ps.src, whole.span.start, whole.toks[ai].start), .toks = src_toks };
            var k = ai + 1;
            var item: Span = undefined;
            var pat: ?Expr = null;
            if (k < whole.toks.len and (whole.toks[k].kind == .lparen or whole.toks[k].kind == .lbrace)) {
                // IT1: a tuple or record pattern. The key's parentheses come after it.
                const close = lex.matching(whole.toks, k) orelse return ps.fail(whole.toks[k].start, "EACH", "Unclosed pattern.", .{});
                const ptoks = whole.toks[k .. close + 1];
                try ps.checkEachPattern(ptoks);
                item = .{ .start = whole.toks[k].start, .end = whole.toks[close].end };
                pat = .{ .span = item, .toks = ptoks };
                k = close + 1;
            } else {
                if (k < whole.toks.len) try ps.checkEachPattern(whole.toks[k .. k + 1]);
                if (k >= whole.toks.len or whole.toks[k].kind != .lower) return ps.fail(whole.toks[ai].start, "EACH", "Expected the item name or a pattern after `as`.", .{});
                item = .{ .start = whole.toks[k].start, .end = whole.toks[k].end };
                k += 1;
            }
            var index: ?Span = null;
            if (k < whole.toks.len and whole.toks[k].kind == .comma) {
                if (k + 1 >= whole.toks.len or whole.toks[k + 1].kind != .lower) return ps.fail(whole.toks[k].start, "EACH", "Expected the index name after `,`.", .{});
                index = .{ .start = whole.toks[k + 1].start, .end = whole.toks[k + 1].end };
                k += 2;
            }
            var key: ?Expr = null;
            if (k < whole.toks.len and whole.toks[k].kind == .lparen) {
                const close = lex.matching(whole.toks, k) orelse return ps.fail(whole.toks[k].start, "EACH", "Unclosed key.", .{});
                key = .{ .span = trimSpan(ps.src, whole.toks[k].end, whole.toks[close].start), .toks = whole.toks[k + 1 .. close] };
                k = close + 1;
            }
            // The options after the key, in any order, each at most once: `select={path}`,
            // `lazy`, `lazy={{{{...}}}}`, `onrange={handler}`.
            var select: ?Expr = null;
            var lazy: ?LazyOpt = null;
            var onrange: ?Attr = null;
            while (k < whole.toks.len and whole.toks[k].kind == .lower) {
                const name = ps.src[whole.toks[k].start..whole.toks[k].end];
                const has_eq = k + 1 < whole.toks.len and whole.toks[k + 1].kind == .eq;
                if (std.mem.eql(u8, name, "lazy") and !has_eq) {
                    // The bare word: every option at its default.
                    if (lazy != null) return ps.fail(whole.toks[k].start, "EACH", "A second `lazy`: each option of `{{#each}}` is there at most once.", .{});
                    lazy = .{ .at = whole.toks[k].start };
                    k += 1;
                    continue;
                }
                if (!has_eq) break;
                if (std.mem.eql(u8, name, "lazy")) {
                    if (lazy != null) return ps.fail(whole.toks[k].start, "EACH", "A second `lazy`: each option of `{{#each}}` is there at most once.", .{});
                    if (k + 2 >= whole.toks.len or whole.toks[k + 2].kind != .lbrace) return ps.fail(whole.toks[k].start, "EACH", "`lazy=` takes the options in two braces: `lazy={{{{ initial: 100 }}}}`.", .{});
                    const close = lex.matching(whole.toks, k + 2) orelse return ps.fail(whole.toks[k].start, "EACH", "Unclosed `lazy={{{{...}}}}`.", .{});
                    if (close == k + 3 or whole.toks[k + 3].kind != .lbrace) return ps.fail(whole.toks[k].start, "EACH", "`lazy=` takes the options in two braces: `lazy={{{{ initial: 100 }}}}`.", .{});
                    const inner = lex.matching(whole.toks, k + 3) orelse return ps.fail(whole.toks[k].start, "EACH", "Unclosed `lazy={{{{...}}}}`.", .{});
                    if (inner + 1 != close) return ps.fail(whole.toks[k].start, "EACH", "`lazy=` takes the options in two braces: `lazy={{{{ initial: 100 }}}}`.", .{});
                    lazy = .{ .at = whole.toks[k].start, .fields = .{ .span = trimSpan(ps.src, whole.toks[k + 3].end, whole.toks[inner].start), .toks = whole.toks[k + 4 .. inner] } };
                    k = close + 1;
                    continue;
                }
                if (std.mem.eql(u8, name, "onrange")) {
                    if (onrange != null) return ps.fail(whole.toks[k].start, "EACH", "A second `onrange=`: each option of `{{#each}}` is there at most once.", .{});
                    if (k + 2 >= whole.toks.len or whole.toks[k + 2].kind != .lbrace) return ps.fail(whole.toks[k].start, "EACH", "`onrange=` takes a handler in braces: `onrange={{|r| shown = r}}`.", .{});
                    const close = lex.matching(whole.toks, k + 2) orelse return ps.fail(whole.toks[k].start, "EACH", "Unclosed `onrange={{...}}`.", .{});
                    if (close == k + 3) return ps.fail(whole.toks[k].start, "EACH", "`onrange={{}}` needs a handler: `onrange={{|r| shown = r}}`.", .{});
                    var e: Expr = .{ .span = trimSpan(ps.src, whole.toks[k + 2].end, whole.toks[close].start), .toks = whole.toks[k + 3 .. close] };
                    var param: ?Span = null;
                    var ctx: ?Span = null;
                    if (handlerParam(ps.src, e.span.start, e.span.end)) |hp| {
                        param = hp.name;
                        ctx = hp.ctx;
                        var t: usize = 0;
                        while (t < e.toks.len and e.toks[t].start < hp.body) t += 1;
                        e = .{ .span = trimSpan(ps.src, hp.body, e.span.end), .toks = e.toks[t..] };
                    }
                    const nm: Span = .{ .start = whole.toks[k].start, .end = whole.toks[k].end };
                    onrange = .{ .name = nm, .form = .on, .prefix = "on", .arg = .{ .start = nm.start + 2, .end = nm.end }, .mods = &.{}, .value = .{ .expr = e }, .param = param, .ctx = ctx };
                    k = close + 1;
                    continue;
                }
                if (std.mem.eql(u8, name, "window")) return ps.fail(whole.toks[k].start, "WINDOW GONE", "`window=` is gone: a lazy list replaces the windowed list. Write `{{#each list as item (key) lazy}}`: the host owns the window, `lazy={{{{ initial: 100 }}}}` tunes it and `onrange={{|r| ...}}` gets the rows in view (docs/TEMPLATES_DESIGN.md 5.13).", .{});
                if (!std.mem.eql(u8, name, "select")) break;
                const slot: *?Expr = &select;
                if (k + 2 >= whole.toks.len or whole.toks[k + 2].kind != .lbrace) return ps.fail(whole.toks[k].start, "EACH", "`{s}=` takes the field in braces: `{s}={{field}}`.", .{ name, name });
                if (slot.* != null) return ps.fail(whole.toks[k].start, "EACH", "A second `{s}=`: each option of `{{#each}}` is there at most once.", .{name});
                const close = lex.matching(whole.toks, k + 2) orelse return ps.fail(whole.toks[k].start, "EACH", "Unclosed `{s}={{...}}`.", .{name});
                if (close == k + 3) return ps.fail(whole.toks[k].start, "EACH", "`select={{}}` needs the field that holds the selected key.", .{});
                slot.* = .{ .span = trimSpan(ps.src, whole.toks[k + 2].end, whole.toks[close].start), .toks = whole.toks[k + 3 .. close] };
                k = close + 1;
            }
            if (k < whole.toks.len) return ps.fail(whole.toks[k].start, "EACH", "Unexpected text: `{{#each list as item (key)}}`, optionally `select={{field}}`, `lazy`, `lazy={{{{ initial: 100 }}}}` and `onrange={{|r| ...}}` after the key.", .{});
            ps.p = tag_end + 1;
            const body = try ps.nodesUntil(.block);
            var else_: ?[]Node = null;
            const t = ps.peekTag();
            if (t.sym == ':' and std.mem.eql(u8, t.word, "else")) {
                _ = ps.word();
                try ps.expectClose("{:else}");
                else_ = try ps.nodesUntil(.block);
            }
            try ps.closeBlock("each", open);
            return .{ .each = .{ .src = src_e, .item = item, .pat = pat, .index = index, .key = key, .body = body, .else_ = else_, .open = @intCast(open), .tag_end = tag_end + 1, .select = select, .lazy = lazy, .onrange = onrange } };
        } else if (std.mem.eql(u8, w, "key")) {
            var e = try ps.hole(ps.p);
            // `{#key e as k}`: `k` is the value of `e`, constant in the block.
            var as_: ?Span = null;
            const n = e.toks.len;
            if (n >= 3 and e.toks[n - 1].kind == .lower and e.toks[n - 2].kind == .lower and
                std.mem.eql(u8, ps.src[e.toks[n - 2].start..e.toks[n - 2].end], "as") and depthAt(e.toks, n - 2) == 0)
            {
                as_ = .{ .start = e.toks[n - 1].start, .end = e.toks[n - 1].end };
                e = .{ .span = trimSpan(ps.src, e.span.start, e.toks[n - 2].start), .toks = e.toks[0 .. n - 2] };
            }
            const body = try ps.nodesUntil(.block);
            try ps.closeBlock("key", open);
            return .{ .key = .{ .e = e, .as_ = as_, .body = body, .open = @intCast(open) } };
        } else if (std.mem.eql(u8, w, "snippet")) {
            const head = try ps.exprTo(ps.p, '}');
            const t = head.toks;
            if (t.len < 3 or t[0].kind != .lower or t[1].kind != .lparen or t[t.len - 1].kind != .rparen)
                return ps.fail(open, "SNIPPET", "Expected `{{#snippet name(param, ...)}}`.", .{});
            var params: std.ArrayList(Span) = .empty;
            var types: std.ArrayList(?Span) = .empty;
            var k: usize = 2;
            while (k < t.len - 1) : (k += 1) {
                if (t[k].kind == .comma) continue;
                if (t[k].kind != .lower) return ps.fail(t[k].start, "SNIPPET", "A snippet parameter is a name.", .{});
                try params.append(ps.gpa, .{ .start = t[k].start, .end = t[k].end });
                const pname = ps.src[t[k].start..t[k].end];
                // P3a (TS1): `name : Type`, the type up to the next comma at depth 0.
                if (k + 1 < t.len - 1 and t[k + 1].kind == .colon) {
                    const colon = t[k + 1].start;
                    const first = k + 2;
                    var last = first;
                    var depth: usize = 0;
                    while (last < t.len - 1) : (last += 1) {
                        switch (t[last].kind) {
                            .lparen, .lbrack, .lbrace => depth += 1,
                            .rparen, .rbrack, .rbrace => depth -|= 1,
                            .comma => if (depth == 0) break,
                            else => {},
                        }
                    }
                    if (last == first) return ps.fail(colon, "SNIPPET TYPE", "`{s} :` has no type: write `{{#snippet {s}({s} : Str)}}`, with the Roc type of the argument.", .{ pname, ps.src[t[0].start..t[0].end], pname });
                    if (!typeParses(t[first..last])) return ps.fail(t[first].start, "SNIPPET TYPE", "The type of the snippet parameter `{s}` is not a Roc type: write a type name, `List(Str)`, `{{ id : U64 }}` or a type variable.", .{pname});
                    try types.append(ps.gpa, .{ .start = t[first].start, .end = t[last - 1].end });
                    k = last - 1;
                    continue;
                }
                try types.append(ps.gpa, null);
            }
            ps.p = head.span.end;
            while (ps.src[ps.p] != '}') ps.p += 1;
            ps.p += 1;
            const body = try ps.nodesUntil(.block);
            try ps.closeBlock("snippet", open);
            return .{ .snippet = .{ .name = .{ .start = t[0].start, .end = t[0].end }, .params = try params.toOwnedSlice(ps.gpa), .types = try types.toOwnedSlice(ps.gpa), .body = body, .open = @intCast(open) } };
        }
        if (std.mem.eql(u8, w, "await")) return .{ .await_ = try ps.awaitBlock(open) };
        if (std.mem.eql(u8, w, "match")) return .{ .match_ = try ps.matchBlock(open) };
        if (std.mem.eql(u8, w, "render")) {
            // {#render name(args)}{:else}fallback{/render}: an optional slot, with the content to
            // show when the use gives none (SR1). Before {:else} the body is empty, as in {#each}.
            const e = try ps.hole(ps.p);
            const t = e.toks;
            if (t.len < 3 or t[0].kind != .lower or t[1].kind != .lparen or lex.matching(t, 1) != t.len - 1)
                return ps.fail(open, "RENDER", "Expected `{{#render name(args)}}{{:else}}fallback{{/render}}`: an optional slot of the component, with the content to show when the use gives none after `{{:else}}`.", .{});
            const before = try ps.nodesUntil(.block);
            const tag = ps.peekTag();
            if (tag.sym != ':' or !std.mem.eql(u8, tag.word, "else")) {
                if (tag.sym == '/' and std.mem.eql(u8, tag.word, "render"))
                    return ps.fail(open, "RENDER", "`{{#render}}` has no `{{:else}}`. The fallback of a slot goes after `{{:else}}`: `{{#render name()}}{{:else}}fallback{{/render}}`. A slot with no fallback is `{{@render name()}}`.", .{});
                return ps.fail(tag.at, "BLOCK MISMATCH", "`{{{c}{s}}}` where `{{:else}}` or `{{/render}}` should close `{{#render}}` from {f}.", .{ tag.sym, tag.word, ps.diag.loc(open) });
            }
            for (before) |n| if (!(n == .text and std.mem.trim(u8, n.text.text(ps.src), " \t\r\n").len == 0))
                return ps.fail(open, "RENDER", "`{{#render}}` has nothing before `{{:else}}`: the fallback of a slot goes after it, `{{#render name()}}{{:else}}fallback{{/render}}`.", .{});
            _ = ps.word();
            try ps.expectClose("{:else}");
            const body = try ps.nodesUntil(.block);
            try ps.closeBlock("render", open);
            return .{ .render = .{ .e = e, .open = @intCast(open), .fallback = body } };
        }
        return ps.fail(open, "UNKNOWN BLOCK", "`{{#{s}}}`: the blocks are `{{#if}}`, `{{#each}}`, `{{#key}}`, `{{#await}}`, `{{#snippet}}`, `{{#render}}` and `{{#match}}`.", .{w});
    }

    /// A literal `delay=` that is no U64 (RT14): why, or null (a whole number, or not a literal:
    /// roc checks the type of an expression).
    fn badDelay(e: []const u8) ?[]const u8 {
        if (e.len == 0) return null;
        if (e[0] == '-') return "a negative number";
        if (e[0] == '"') return "a string";
        if (!std.ascii.isDigit(e[0])) return null;
        if (std.mem.indexOfScalar(u8, e, '.') != null) return "not a whole number";
        const digits = if (std.mem.endsWith(u8, e, ".U64")) e[0 .. e.len - 4] else e;
        _ = std.fmt.parseInt(u64, digits, 0) catch return "not a number of type U64";
        return null;
    }

    /// `{#await TASK [then NAME] [key={EXPR}] [delay={MS}]}`, then the parts up to `{/await}`
    /// (AW3; `delay=`, RT14).
    fn awaitBlock(ps: *Parser, open: usize) error{ Reported, OutOfMemory }!Await {
        while (ps.p < ps.src.len and (ps.src[ps.p] == ' ' or ps.src[ps.p] == '\t')) ps.p += 1;
        if (ps.p < ps.src.len and ps.src[ps.p] == '}') return ps.fail(open, "AWAIT", "`{{#await}}` needs a task: `{{#await |io| load!(id, io)}}`.", .{});
        const whole = try ps.exprTo(ps.p, '}');
        // The span is trimmed: white space (a new line) may stand before the `}`.
        const tag_end: u32 = @intCast(std.mem.indexOfScalarPos(u8, ps.src, whole.span.end, '}').?);
        const t = whole.toks;
        // The task ends at the first `then`, `key=` or `delay=` outside brackets.
        var end: usize = t.len;
        for (t, 0..) |tk, k| {
            if (tk.kind != .lower or depthAt(t, k) != 0) continue;
            const word_ = ps.src[tk.start..tk.end];
            if (std.mem.eql(u8, word_, "then") or ((std.mem.eql(u8, word_, "key") or std.mem.eql(u8, word_, "delay")) and k + 1 < t.len and t[k + 1].kind == .eq)) {
                end = k;
                break;
            }
        }
        if (end == 0) return ps.fail(open, "AWAIT", "`{{#await}}` has no task before `{s}`: `{{#await |io| load!(id, io)}}`.", .{ps.src[t[0].start..t[0].end]});
        const task: Expr = .{ .span = trimSpan(ps.src, whole.span.start, if (end < t.len) t[end].start else whole.span.end), .toks = t[0..end] };
        var k = end;
        var short = false;
        var then_name: ?Span = null;
        if (k < t.len and std.mem.eql(u8, ps.src[t[k].start..t[k].end], "then") and !(k + 1 < t.len and t[k + 1].kind == .eq)) {
            short = true;
            k += 1;
            if (k < t.len and t[k].kind == .lower and !(k + 1 < t.len and t[k + 1].kind == .eq)) {
                then_name = .{ .start = t[k].start, .end = t[k].end };
                k += 1;
            }
        }
        var key: ?Expr = null;
        var delay: ?Expr = null;
        // The attributes, in any order: `key={e}` and `delay={ms}` (RT14).
        while (k < t.len and t[k].kind == .lower and k + 1 < t.len and t[k + 1].kind == .eq) {
            const name = ps.src[t[k].start..t[k].end];
            const is_key = std.mem.eql(u8, name, "key");
            if (!is_key and !std.mem.eql(u8, name, "delay")) break;
            if (if (is_key) key != null else delay != null) return ps.fail(t[k].start, "AWAIT", "A second `{s}=` on `{{#await}}`.", .{name});
            if (is_key) {
                if (k + 2 >= t.len or t[k + 2].kind != .lbrace) return ps.fail(t[k].start, "AWAIT", "`key=` takes an expression in braces: `key={{\"${{id}}/${{retry}}\"}}`.", .{});
                const close = lex.matching(t, k + 2) orelse return ps.fail(t[k].start, "AWAIT", "Unclosed `key={{...}}`.", .{});
                if (close == k + 3) return ps.fail(t[k].start, "AWAIT", "`key={{}}` needs an expression: `key={{\"${{id}}/${{retry}}\"}}`.", .{});
                key = .{ .span = trimSpan(ps.src, t[k + 2].end, t[close].start), .toks = t[k + 3 .. close] };
                k = close + 1;
            } else {
                if (k + 2 >= t.len or t[k + 2].kind != .lbrace) return ps.fail(t[k].start, "AWAIT", "`delay=` takes the milliseconds in braces, a number or a model expression of type U64: `delay={{150}}`.", .{});
                const close = lex.matching(t, k + 2) orelse return ps.fail(t[k].start, "AWAIT", "Unclosed `delay={{...}}`.", .{});
                if (close == k + 3) return ps.fail(t[k].start, "AWAIT", "`delay={{}}` needs the milliseconds: `delay={{150}}`.", .{});
                const d: Expr = .{ .span = trimSpan(ps.src, t[k + 2].end, t[close].start), .toks = t[k + 3 .. close] };
                if (badDelay(ps.src[d.span.start..d.span.end])) |why| return ps.fail(d.span.start, "AWAIT", "`delay={{{s}}}`: {s}. The delay is a whole number of milliseconds (U64), a literal or a model expression: `delay={{150}}`, `delay={{wait_ms}}`.", .{ ps.src[d.span.start..d.span.end], why });
                delay = d;
                k = close + 1;
            }
        }
        if (k < t.len) return ps.fail(t[k].start, "AWAIT", "Unexpected text: `{{#await task}}`, `{{#await task then value}}`, optionally `key={{expression}}` and `delay={{ms}}` at the end.", .{});
        ps.p = tag_end + 1;
        const first = try ps.nodesUntil(.block);
        var pending: []Node = first;
        var then_: ?AwaitPart = null;
        var catch_: ?AwaitPart = null;
        if (short) {
            pending = &.{};
            then_ = .{ .name = then_name, .body = first, .at = @intCast(open) };
        }
        while (true) {
            const tg = ps.peekTag();
            if (tg.sym != ':') break;
            const is_then = std.mem.eql(u8, tg.word, "then");
            if (!is_then and !std.mem.eql(u8, tg.word, "catch"))
                return ps.fail(tg.at, "AWAIT", "`{{:{s}}}` in `{{#await}}`: its parts are `{{:then value}}` and `{{:catch error}}`.", .{tg.word});
            if (is_then and short) return ps.fail(tg.at, "AWAIT", "A `{{:then}}` in `{{#await ... then ...}}`, which is its `then` part already.", .{});
            if (is_then and then_ != null) return ps.fail(tg.at, "AWAIT", "A second `{{:then}}`: an `{{#await}}` has one.", .{});
            if (!is_then and catch_ != null) return ps.fail(tg.at, "AWAIT", "A second `{{:catch}}`: an `{{#await}}` has one.", .{});
            if (is_then and catch_ != null) return ps.fail(tg.at, "AWAIT", "`{{:then}}` after `{{:catch}}`: the `then` part comes first.", .{});
            _ = ps.word();
            while (ps.p < ps.src.len and (ps.src[ps.p] == ' ' or ps.src[ps.p] == '\t')) ps.p += 1;
            var name: ?Span = null;
            if (ps.p < ps.src.len and (std.ascii.isLower(ps.src[ps.p]) or ps.src[ps.p] == '_')) {
                const ns = ps.p;
                while (ps.p < ps.src.len and (std.ascii.isAlphanumeric(ps.src[ps.p]) or ps.src[ps.p] == '_')) ps.p += 1;
                name = .{ .start = @intCast(ns), .end = @intCast(ps.p) };
            }
            try ps.expectClose(if (is_then) "{:then}" else "{:catch}");
            const body = try ps.nodesUntil(.block);
            const part: AwaitPart = .{ .name = name, .body = body, .at = @intCast(tg.at) };
            if (is_then) then_ = part else catch_ = part;
        }
        try ps.closeBlock("await", open);
        return .{ .task = task, .key = key, .delay = delay, .pending = pending, .then_ = then_, .catch_ = catch_, .short = short, .open = @intCast(open), .tag_end = tag_end + 1 };
    }

    /// `{#match e}`, then `{:case PAT [if GUARD]}` parts up to `{/match}` (JF5). Only white
    /// space before the first case. `{:else}` is an error: `{:case _}` is the one spelling.
    fn matchBlock(ps: *Parser, open: usize) error{ Reported, OutOfMemory }!Match {
        while (ps.p < ps.src.len and (ps.src[ps.p] == ' ' or ps.src[ps.p] == '\t')) ps.p += 1;
        if (ps.p < ps.src.len and ps.src[ps.p] == '}') return ps.fail(open, "MATCH", "`{{#match}}` needs a value: `{{#match state}}`.", .{});
        const e = try ps.hole(ps.p);
        const lead = try ps.nodesUntil(.block);
        for (lead) |n| if (n != .text or std.mem.trim(u8, n.text.text(ps.src), " \t\r\n").len > 0)
            return ps.fail(switch (n) {
                .element => |x| x.open,
                .text => |x| x.start,
                .expr => |x| x.span.start - 1,
                else => open,
            }, "MATCH", "Content before the first `{{:case}}`: a `{{#match}}` holds only cases, `{{:case Pattern}}...`.", .{});
        var cases: std.ArrayList(Case) = .empty;
        while (true) {
            const t = ps.peekTag();
            if (t.sym != ':') break;
            if (std.mem.eql(u8, t.word, "else")) return ps.fail(t.at, "MATCH ELSE", "`{{:else}}` in a `{{#match}}`: write `{{:case _}}` for the case that takes any other value.", .{});
            if (!std.mem.eql(u8, t.word, "case")) return ps.fail(t.at, "MATCH", "`{{:{s}}}` in a `{{#match}}`: its parts are `{{:case Pattern}}`.", .{t.word});
            _ = ps.word();
            while (ps.p < ps.src.len and (ps.src[ps.p] == ' ' or ps.src[ps.p] == '\t')) ps.p += 1;
            if (ps.p < ps.src.len and ps.src[ps.p] == '}') return ps.fail(t.at, "MATCH", "`{{:case}}` needs a pattern: `{{:case Loaded(title)}}`, or `{{:case _}}` for any other value.", .{});
            const whole = try ps.hole(ps.p);
            // The guard starts at the first `if` outside brackets.
            var pat = whole;
            var guard: ?Expr = null;
            for (whole.toks, 0..) |tk, k| {
                if (tk.kind != .lower or depthAt(whole.toks, k) != 0 or !std.mem.eql(u8, ps.src[tk.start..tk.end], "if")) continue;
                if (k == 0) return ps.fail(t.at, "MATCH", "`{{:case}}` has no pattern before `if`.", .{});
                if (k + 1 == whole.toks.len) return ps.fail(tk.start, "MATCH", "`if` with no condition: `{{:case Failed(e) if retries < 3}}`.", .{});
                pat = .{ .span = trimSpan(ps.src, whole.span.start, tk.start), .toks = whole.toks[0..k] };
                guard = .{ .span = trimSpan(ps.src, whole.toks[k + 1].start, whole.span.end), .toks = whole.toks[k + 1 ..] };
                break;
            }
            const body = try ps.nodesUntil(.block);
            try cases.append(ps.gpa, .{ .pat = pat, .guard = guard, .body = body, .at = @intCast(t.at) });
        }
        if (cases.items.len == 0) return ps.fail(open, "MATCH", "This `{{#match}}` has no `{{:case}}`: `{{#match state}}{{:case Ready}}...{{/match}}`.", .{});
        try ps.closeBlock("match", open);
        return .{ .e = e, .cases = try cases.toOwnedSlice(ps.gpa), .open = @intCast(open) };
    }

    /// `{@render e}` or `{@render e key={k}}` (docs/RENDER_VALUE_DESIGN.md 3.1): the options are
    /// the tokens from the first `name =` at depth 0 after the first token of `e`.
    fn renderTag(ps: *Parser, open: usize) !Render {
        const usage = "`{{@render e}}` takes a view, then at most the option `key={{k}}`: `{{@render ReadmeView.view(doc) key={{doc.id}}}}`.";
        var q = ps.p;
        while (q < ps.src.len and std.ascii.isWhitespace(ps.src[q])) q += 1;
        if (q >= ps.src.len or ps.src[q] == '}') return ps.fail(open, "RENDER", "`{{@render}}` has no expression. " ++ usage, .{});
        const whole = try ps.hole(ps.p);
        const t = whole.toks;
        var first: ?usize = null;
        for (t, 0..) |tk, k| if (tk.kind == .lower and k + 1 < t.len and t[k + 1].kind == .eq and depthAt(t, k) == 0) {
            first = k;
            break;
        };
        const k0 = first orelse return .{ .e = whole, .open = @intCast(open) };
        if (k0 == 0) return ps.fail(t[0].start, "RENDER", "`{{@render}}` has no expression before its option. " ++ usage, .{});
        var key: ?Expr = null;
        var k = k0;
        while (k < t.len) {
            const name = ps.src[t[k].start..t[k].end];
            if (t[k].kind != .lower or k + 1 >= t.len or t[k + 1].kind != .eq)
                return ps.fail(t[k].start, "RENDER", "`{s}` after the option of `{{@render}}`: only options go there. " ++ usage, .{name});
            if (!std.mem.eql(u8, name, "key"))
                return ps.fail(t[k].start, "RENDER", "`{s}=` is not an option of `{{@render}}`. " ++ usage, .{name});
            if (key != null) return ps.fail(t[k].start, "RENDER", "`key=` two times: `{{@render}}` takes it once. " ++ usage, .{});
            if (k + 2 >= t.len or t[k + 2].kind != .lbrace)
                return ps.fail(t[k].start, "RENDER", "`key=` takes its value in braces: `key={{doc.id}}`.", .{});
            const close = lex.matching(t, k + 2) orelse return ps.fail(t[k + 2].start, "RENDER", "`key={{` has no closing `}}`.", .{});
            if (close == k + 3) return ps.fail(t[k].start, "RENDER", "`key={{}}` is empty: give the key, `key={{doc.id}}`.", .{});
            key = .{ .span = trimSpan(ps.src, t[k + 2].end, t[close].start), .toks = t[k + 3 .. close] };
            k = close + 1;
        }
        const e: Expr = .{ .span = trimSpan(ps.src, whole.span.start, t[k0 - 1].end), .toks = t[0..k0] };
        return .{ .e = e, .open = @intCast(open), .key = key };
    }

    fn atTag(ps: *Parser) !Node {
        const open = ps.p;
        const w = ps.word();
        if (std.mem.eql(u8, w, "render")) return .{ .render = try ps.renderTag(open) };
        if (std.mem.eql(u8, w, "load")) {
            const e = try ps.hole(ps.p);
            if (e.toks.len == 0) return ps.fail(open, "LOAD NAME", "`{{@load}}` names the loads to keep loaded: `{{@load user}}`, `{{@load user, team}}`, `{{@load row = member(id)}}`.", .{});
            const n = try ps.gpa.create(Load);
            n.* = .{ .e = e, .open = @intCast(open) };
            return .{ .element = .{ .tag = .{ .start = @intCast(open + 2), .end = @intCast(open + 6) }, .attrs = &.{}, .kids = &.{}, .open = @intCast(open), .load = n } };
        }
        if (!std.mem.eql(u8, w, "const")) return ps.fail(open, "UNKNOWN TAG", "`{{@{s}}}`: the tags are `{{@const x = e}}`, `{{@load ...}}` and `{{@render ...}}`.", .{w});
        while (ps.p < ps.src.len and ps.src[ps.p] == ' ') ps.p += 1;
        const ns = ps.p;
        while (ps.p < ps.src.len and (std.ascii.isAlphanumeric(ps.src[ps.p]) or ps.src[ps.p] == '_')) ps.p += 1;
        const name: Span = .{ .start = @intCast(ns), .end = @intCast(ps.p) };
        while (ps.p < ps.src.len and ps.src[ps.p] == ' ') ps.p += 1;
        if (name.start == name.end or ps.p >= ps.src.len or ps.src[ps.p] != '=')
            return ps.fail(open, "CONST", "Expected `{{@const name = expression}}`.", .{});
        const e = try ps.hole(ps.p + 1);
        return .{ .const_ = .{ .name = name, .e = e, .open = @intCast(open) } };
    }
};

/// The tokens of a Roc type (P3a): names, brackets, `:` and `,` of records, `->`, `=>`, `.` of a
/// qualified name and `..`. A literal, a `=`, a `|` or a `;` is not a type, nor are unbalanced brackets.
fn typeParses(toks: []const lex.Tok) bool {
    var depth: usize = 0;
    for (toks) |tk| switch (tk.kind) {
        .lower, .upper, .dot, .dotdot, .colon, .comma, .fat_arrow, .op => {},
        .lparen, .lbrack, .lbrace => depth += 1,
        .rparen, .rbrack, .rbrace => {
            if (depth == 0) return false;
            depth -= 1;
        },
        .num, .str, .chr, .pipe, .eq, .semicolon => return false,
    };
    if (depth != 0) return false;
    return switch (toks[0].kind) {
        .lower, .upper, .lparen, .lbrack, .lbrace => true,
        else => false,
    };
}

fn depthAt(toks: []const lex.Tok, k: usize) usize {
    var d: usize = 0;
    for (toks[0..k]) |t| switch (t.kind) {
        .lparen, .lbrack, .lbrace => d += 1,
        .rparen, .rbrack, .rbrace => d -|= 1,
        else => {},
    };
    return d;
}

pub fn trimSpan(src: []const u8, start: usize, end: usize) Span {
    var s = start;
    var e = end;
    while (s < e and std.ascii.isWhitespace(src[s])) s += 1;
    while (e > s and std.ascii.isWhitespace(src[e - 1])) e -= 1;
    return .{ .start = @intCast(s), .end = @intCast(e) };
}

// ---- P3: script scan ----

fn isBlank(s: []const u8) bool {
    return std.mem.trim(u8, s, " \t\r").len == 0;
}

fn lineStart(src: []const u8, at: usize) usize {
    return if (std.mem.lastIndexOfScalar(u8, src[0..at], '\n')) |nl| nl + 1 else 0;
}

/// `1 tab`, `4 spaces`.
fn indentName(gpa: std.mem.Allocator, indent: []const u8) ![]const u8 {
    if (indent.len == 0) return "no indentation";
    const tabs = std.mem.count(u8, indent, "\t");
    if (tabs > 0 and tabs < indent.len) return "tabs and spaces";
    const one = indent.len == 1;
    return countOf(gpa, @intCast(indent.len), if (tabs > 0) (if (one) " tab" else " tabs") else if (one) " space" else " spaces");
}

fn countOf(gpa: std.mem.Allocator, n: u32, what: []const u8) ![]const u8 {
    return std.fmt.allocPrint(gpa, "{d}{s}", .{ n, what });
}

/// The indentation of a script: the white space before its first line of code, not on the line of
/// its tag. `body` can be a part of a script, from the first character of a line. Null: no code.
pub fn indentOf(src: []const u8, body: Span) ?Span {
    var p = lineStart(src, body.start);
    if (!isBlank(src[p..body.start])) p = (std.mem.indexOfScalarPos(u8, src[0..body.end], body.start, '\n') orelse return null) + 1;
    while (p < body.end) {
        const nl = std.mem.indexOfScalarPos(u8, src[0..body.end], p, '\n') orelse body.end;
        const code = std.mem.trimStart(u8, src[p..nl], " \t");
        if (!isBlank(code) and code[0] != '#') return .{ .start = @intCast(p), .end = @intCast(nl - code.len) };
        p = nl + 1;
    }
    return null;
}

/// `src` for a scan of the lines of a script at column 0. The indentation of the script goes from
/// the start of each line to the end of the line before (`\n\tx = 1` is `\t\nx = 1`), so every other
/// character keeps its offset. With no indentation, it is `src`.
pub fn outdent(gpa: std.mem.Allocator, src: []const u8, body: Span) ![]const u8 {
    const span = indentOf(src, body) orelse return src;
    const indent = span.text(src);
    if (indent.len == 0) return src;
    const out = try gpa.dupe(u8, src);
    var at: usize = body.start;
    while (std.mem.indexOfScalarPos(u8, src[0..body.end], at, '\n')) |nl| {
        at = nl + 1;
        if (!std.mem.startsWith(u8, src[at..body.end], indent)) continue;
        @memcpy(out[nl..][0..indent.len], indent);
        out[nl + indent.len] = '\n';
    }
    return out;
}

pub const Alias = struct {
    name: []const u8, // `Todo`, `Pair(a)`
    body: []const u8, // the type text after `:`
    at: u32 = 0, // byte offset of the alias line in the file
};

fn lineIndented(s: []const u8, e: usize) bool {
    return e + 1 < s.len and (s[e + 1] == ' ' or s[e + 1] == '\t');
}

/// The end of the alias body that starts at `from` (its first line ends at `nl`): a line that is
/// indented, or that is inside an open `{`, `[` or `(`, goes on with the body.
fn aliasEnd(src: []const u8, from: usize, nl: usize) usize {
    var depth: usize = 0;
    var e = nl;
    var scan = from;
    while (true) {
        var k = scan;
        while (k < e) : (k += 1) switch (src[k]) {
            '#' => break,
            '"' => {
                k += 1;
                while (k < e and src[k] != '"') k += if (src[k] == '\\') 2 else 1;
            },
            '(', '[', '{' => depth += 1,
            ')', ']', '}' => depth -|= 1,
            else => {},
        };
        if (e >= src.len) break;
        if (depth == 0 and !lineIndented(src, e)) break;
        scan = e + 1;
        e = std.mem.indexOfScalarPos(u8, src, e + 1, '\n') orelse src.len;
    }
    if (depth > 0) {
        // The brackets never close: the old rule, indented lines only.
        e = nl;
        while (e < src.len and lineIndented(src, e)) e = std.mem.indexOfScalarPos(u8, src, e + 1, '\n') orelse src.len;
    }
    return e;
}

pub const Field = struct { name: []const u8, ty: []const u8 };

pub const ScriptInfo = struct {
    imports: [][]const u8, // `import ...` lines
    aliases: []Alias,
    names: []Span, // top-level value names (offsets in the file)
    first_line: u32, // byte offset of the first copied line (after imports and blank lines)
    copy: Span, // the copied text (no imports at the start, no blank lines at the ends)
};

/// Scan the lines of a script that start at its indentation. Imports must come first.
pub fn scanScript(gpa: std.mem.Allocator, user_src: []const u8, body: Span) !ScriptInfo {
    const src = try outdent(gpa, user_src, body);
    var imports: std.ArrayList([]const u8) = .empty;
    var aliases: std.ArrayList(Alias) = .empty;
    var names: std.ArrayList(Span) = .empty;
    var p: usize = body.start;
    // Skip the rest of the `<script>` line.
    if (std.mem.indexOfScalarPos(u8, src[0..body.end], p, '\n')) |nl| {
        if (std.mem.trim(u8, src[p..nl], " \t\r").len == 0) p = nl + 1;
    }
    // A definition on the line of the tag.
    while (p < body.end and p > 0 and src[p - 1] != '\n' and (src[p] == ' ' or src[p] == '\t')) p += 1;
    var copy_start: ?usize = null;
    var last_nonblank_end: usize = p;
    while (p < body.end) {
        const nl = std.mem.indexOfScalarPos(u8, src[0..body.end], p, '\n') orelse body.end;
        const line = src[p..nl];
        var skip_to = nl; // the end of the lines that this one takes (an alias body)
        const blank = std.mem.trim(u8, line, " \t\r").len == 0;
        if (copy_start == null and std.mem.startsWith(u8, line, "import ")) {
            try imports.append(gpa, user_src[p..][0..std.mem.trimEnd(u8, line, " \t\r").len]);
        } else if (copy_start == null and blank) {
            // leading blank line
        } else {
            if (copy_start == null) copy_start = p;
            if (!blank) last_nonblank_end = nl;
            if (line.len > 0 and (std.ascii.isAlphabetic(line[0]) or line[0] == '_')) {
                var q: usize = 0;
                while (q < line.len and (std.ascii.isAlphanumeric(line[q]) or line[q] == '_' or line[q] == '!')) q += 1;
                const name = line[0..q];
                if (std.ascii.isUpper(line[0])) {
                    // `Name :` or `Name(a) :` is an alias; `:=` and `::` are nominal.
                    var r = q;
                    if (r < line.len and line[r] == '(') {
                        while (r < line.len and line[r] != ')') r += 1;
                        r += 1;
                    }
                    const head = line[0..r];
                    const rest = std.mem.trimStart(u8, line[r..], " ");
                    if (rest.len > 0 and rest[0] == ':' and !(rest.len > 1 and (rest[1] == '=' or rest[1] == ':'))) {
                        // The body runs to the next column-0 line, but an open bracket keeps it going.
                        const start_body = @intFromPtr(rest.ptr) - @intFromPtr(src.ptr) + 1;
                        const e = @min(aliasEnd(src[0..body.end], start_body, nl), body.end);
                        skip_to = e;
                        last_nonblank_end = @max(last_nonblank_end, p + std.mem.trimEnd(u8, src[p..e], " \t\r\n").len);
                        // The texts are parts of the caller's source.
                        try aliases.append(gpa, .{ .name = user_src[p..][0..head.len], .body = trimSpan(src, start_body, e).text(user_src), .at = @intCast(p) });
                    }
                } else if (!std.mem.eql(u8, name, "expect") and !std.mem.eql(u8, name, "import")) {
                    const off = p;
                    try names.append(gpa, .{ .start = @intCast(off), .end = @intCast(off + q) });
                }
            }
        }
        p = skip_to + 1;
    }
    const cs = copy_start orelse body.end;
    // Deduplicate names (`f :` and `f =`).
    var uniq: std.ArrayList(Span) = .empty;
    outer: for (names.items) |n| {
        for (uniq.items) |u| if (std.mem.eql(u8, u.text(src), n.text(src))) continue :outer;
        try uniq.append(gpa, n);
    }
    return .{
        .imports = try imports.toOwnedSlice(gpa),
        .aliases = try aliases.toOwnedSlice(gpa),
        .names = try uniq.toOwnedSlice(gpa),
        .first_line = @intCast(cs),
        .copy = .{ .start = @intCast(cs), .end = @intCast(@max(cs, last_nonblank_end)) },
    };
}

/// `s` after its leading white space and `#` comments.
fn skipComments(s: []const u8) []const u8 {
    var r = std.mem.trimStart(u8, s, " \t\r\n");
    while (r.len > 0 and r[0] == '#') r = std.mem.trimStart(u8, r[std.mem.indexOfScalar(u8, r, '\n') orelse r.len ..], " \t\r\n");
    return r;
}

/// `ty` without its `#` comments. A type text with none is returned as it is (a part of the source).
fn dropComments(gpa: std.mem.Allocator, ty: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, ty, '#') == null) return ty;
    var out: std.ArrayList(u8) = .empty;
    var it = std.mem.splitScalar(u8, ty, '\n');
    while (it.next()) |l| {
        const part = std.mem.trim(u8, l[0 .. std.mem.indexOfScalar(u8, l, '#') orelse l.len], " \t\r");
        if (part.len == 0) continue;
        if (out.items.len > 0) try out.append(gpa, ' ');
        try out.appendSlice(gpa, part);
    }
    return out.toOwnedSlice(gpa);
}

/// The fields of a record type text `{ a : T, b : U }` (also open: `{ a : T, .. }`), or null.
pub fn recordFields(gpa: std.mem.Allocator, ty: []const u8) !?[]Field {
    const t = std.mem.trim(u8, ty, " \t\r\n");
    if (t.len < 2 or t[0] != '{' or t[t.len - 1] != '}') return null;
    var out: std.ArrayList(Field) = .empty;
    const inner = t[1 .. t.len - 1];
    var depth: usize = 0;
    var start: usize = 0;
    var k: usize = 0;
    while (k <= inner.len) : (k += 1) {
        const c: u8 = if (k < inner.len) inner[k] else ',';
        switch (c) {
            // A comment runs to the end of its line.
            '#' => k = (std.mem.indexOfScalarPos(u8, inner, k, '\n') orelse inner.len) - 1,
            '(', '[', '{' => depth += 1,
            ')', ']', '}' => depth -|= 1,
            ',' => if (depth == 0) {
                const part = std.mem.trim(u8, skipComments(inner[start..@min(k, inner.len)]), " \t\r\n");
                start = k + 1;
                // `..`: an open record. `..rest` has no known fields.
                if (part.len == 0 or std.mem.eql(u8, part, "..")) continue;
                const colon = std.mem.indexOfScalar(u8, part, ':') orelse return null;
                try out.append(gpa, .{ .name = std.mem.trim(u8, part[0..colon], " \t"), .ty = try dropComments(gpa, std.mem.trim(u8, part[colon + 1 ..], " \t\r\n")) });
            },
            else => {},
        }
    }
    return try out.toOwnedSlice(gpa);
}

test "alias body: a closing bracket at column 0 ends the alias, the next definition does not join it" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const forms = [_][]const u8{
        "Model : {\n\tn : U64,\n\ts : Str,\n}\nnext = 1\n",
        "Model : {\r\n\tn : U64,\r\n\ts : Str,\r\n}\r\nnext = 1\r\n",
        "Model : {\n\n\t# a comment with a } and a ]\n\tn : U64,\n\n\ts : Str,\n}\nnext = 1\n",
        "Model : {\nn : U64,\ns : Str,\n}\nnext = 1\n",
        "Model : {\n\tn : U64,\n\ts : { a : Str, b : List(U64) },\n\tp : (U64,\n\t\tStr),\n}\nnext = 1\n",
        "Model : { n : U64,\n\ts : Str }\nnext = 1\n",
        "Model : { n : U64, s : Str }\nnext = 1\n",
        "Model :\n\t{ n : U64, s : Str }\nnext = 1\n",
    };
    for (forms) |f| {
        const src = try std.fmt.allocPrint(a, "{s}", .{f});
        const info = try scanScript(a, src, .{ .start = 0, .end = @intCast(src.len) });
        try std.testing.expectEqual(@as(usize, 1), info.aliases.len);
        try std.testing.expectEqual(@as(u32, 0), info.aliases[0].at);
        try std.testing.expect(std.mem.endsWith(u8, info.aliases[0].body, "}"));
        try std.testing.expect(std.mem.indexOf(u8, info.aliases[0].body, "next") == null);
        const fs = (try recordFields(a, info.aliases[0].body)).?;
        try std.testing.expect(fs.len >= 2);
        try std.testing.expectEqualStrings("n", fs[0].name);
        try std.testing.expectEqual(@as(usize, 1), info.names.len);
    }
    // `]` and `)` at column 0 close a list and a tuple type; two aliases stay two.
    const two = "Props : {\n\tp : (U64,\n\tStr\n),\n\tl : List(\nStr\n),\n}\nBinds : {\n\tv : U64,\n}\n";
    const info = try scanScript(a, two, .{ .start = 0, .end = @intCast(two.len) });
    try std.testing.expectEqual(@as(usize, 2), info.aliases.len);
    try std.testing.expectEqual(@as(usize, 2), (try recordFields(a, info.aliases[0].body)).?.len);
    try std.testing.expectEqual(@as(usize, 1), (try recordFields(a, info.aliases[1].body)).?.len);
    try std.testing.expectEqual(@as(u32, @intCast(std.mem.indexOf(u8, two, "Binds").?)), info.aliases[1].at);
    // An alias whose bracket never closes stops where it did before: at the next column-0 line.
    const open = "Model : {\n\tn : U64,\nnext = 1\n";
    const oi = try scanScript(a, open, .{ .start = 0, .end = @intCast(open.len) });
    try std.testing.expectEqualStrings("{\n\tn : U64,", oi.aliases[0].body);
}

test "record fields" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const f = (try recordFields(arena.allocator(), "{ todos : List(Todo), pair : (Str, U64), r : { a : Str } }")).?;
    try std.testing.expectEqual(@as(usize, 3), f.len);
    try std.testing.expectEqualStrings("List(Todo)", f[0].ty);
    try std.testing.expectEqualStrings("(Str, U64)", f[1].ty);
    try std.testing.expectEqualStrings("{ a : Str }", f[2].ty);
    const open = (try recordFields(arena.allocator(), "{ todos : List(Todo), .. }")).?;
    try std.testing.expectEqual(@as(usize, 1), open.len);
    try std.testing.expectEqualStrings("List(Todo)", open[0].ty);
    try std.testing.expectEqual(@as(?[]Field, null), try recordFields(arena.allocator(), "{ todos : List(Todo), ..rest }"));
    const noted = (try recordFields(arena.allocator(), "{\n\t# the level, 1 : 6\n\tlevel : U64, # a, b\n\tr : {\n\t\ta : Str, # } x\n\t\tb : U8\n\t} # last\n}")).?;
    try std.testing.expectEqual(@as(usize, 2), noted.len);
    try std.testing.expectEqualStrings("level", noted[0].name);
    try std.testing.expectEqualStrings("U64", noted[0].ty);
    try std.testing.expectEqualStrings("r", noted[1].name);
    try std.testing.expectEqualStrings("{ a : Str, b : U8 }", noted[1].ty);
}

test "attribute names: prefix, arg and modifiers by grammar only (docs/BOINK_SCHEMA.md 2.1)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "<p in:fade|global|x={v} onkeydown|shape={a} on={b} class:done={c} on:click=\"y\" title onx:y={d} :odd|={e} />";
    var d: Diag = .{ .gpa = arena.allocator(), .file = "", .src = src };
    var ps: Parser = .{ .src = src, .gpa = arena.allocator(), .diag = &d };
    const file = try ps.parseFile();
    const at = file.nodes[0].element.attrs;
    const Want = struct { form: Form, prefix: []const u8, arg: []const u8, mods: []const []const u8 };
    const want = [_]Want{
        .{ .form = .directive, .prefix = "in", .arg = "fade", .mods = &.{ "global", "x" } },
        .{ .form = .on, .prefix = "on", .arg = "keydown", .mods = &.{"shape"} },
        .{ .form = .on, .prefix = "on", .arg = "", .mods = &.{} },
        .{ .form = .directive, .prefix = "class", .arg = "done", .mods = &.{} },
        .{ .form = .directive, .prefix = "on", .arg = "click", .mods = &.{} },
        .{ .form = .plain, .prefix = "", .arg = "title", .mods = &.{} },
        .{ .form = .on, .prefix = "on", .arg = "x:y", .mods = &.{} },
        .{ .form = .directive, .prefix = "", .arg = "odd", .mods = &.{""} },
    };
    try std.testing.expectEqual(want.len, at.len);
    for (want, at) |w, a| {
        try std.testing.expectEqual(w.form, a.form);
        try std.testing.expectEqualStrings(w.prefix, a.prefix);
        try std.testing.expectEqualStrings(w.arg, a.arg.text(src));
        try std.testing.expectEqual(w.mods.len, a.mods.len);
        for (w.mods, a.mods) |wm, am| try std.testing.expectEqualStrings(wm, am.text(src));
    }
    try std.testing.expectEqualStrings("in:fade|global|x", at[0].name.text(src));
    try std.testing.expect(at[0].value == .expr);
}

test "a handler's parameter: `|e|` or `|_|` before the body, only on an `on` attribute (4.5)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "<p onclick={|e| n = e} onkeydown|shape={ | _ | xs = []} on={|t|n = t; m = t} title={|x| x} onblur={n = 1} oninput={|a, b| n = a} onfocus={|a, b, c| n = a} />";
    var d: Diag = .{ .gpa = arena.allocator(), .file = "", .src = src };
    var ps: Parser = .{ .src = src, .gpa = arena.allocator(), .diag = &d };
    const file = try ps.parseFile();
    const at = file.nodes[0].element.attrs;
    const Want = struct { param: ?[]const u8, body: []const u8, toks: usize, ctx: ?[]const u8 = null };
    const want = [_]Want{
        .{ .param = "e", .body = "n = e", .toks = 3 },
        .{ .param = "_", .body = "xs = []", .toks = 4 },
        .{ .param = "t", .body = "n = t; m = t", .toks = 7 },
        // Not a handler: the braces are an expression (a lambda) as before.
        .{ .param = null, .body = "|x| x", .toks = 4 },
        // A handler with no parameter, or with three: gen reports it.
        .{ .param = null, .body = "n = 1", .toks = 3 },
        // The second parameter is the handler's `Ctx` (4.5.1).
        .{ .param = "a", .body = "n = a", .toks = 3, .ctx = "b" },
        .{ .param = null, .body = "|a, b, c| n = a", .toks = 10 },
    };
    try std.testing.expectEqual(want.len, at.len);
    for (want, at) |w, a| {
        if (w.param) |wp| try std.testing.expectEqualStrings(wp, a.param.?.text(src)) else try std.testing.expect(a.param == null);
        if (w.ctx) |wc| try std.testing.expectEqualStrings(wc, a.ctx.?.text(src)) else try std.testing.expect(a.ctx == null);
        try std.testing.expectEqualStrings(w.body, a.value.expr.span.text(src));
        try std.testing.expectEqual(w.toks, a.value.expr.toks.len);
        try std.testing.expect(a.value.expr.toks[0].start == a.value.expr.span.start);
    }
    try std.testing.expect(handlerParam("|e|", 0, 3) != null and handlerParam("||", 0, 2) == null and handlerParam("|E|", 0, 3) == null and handlerParam("|e", 0, 2) == null);
}

test "tag names: `_` in a tag (DVUI `text_input`), self-closed and with an end tag" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "<column><text_input id=\"n\" /><menu_item>Open</menu_item></column>";
    var d: Diag = .{ .gpa = arena.allocator(), .file = "", .src = src };
    var ps: Parser = .{ .src = src, .gpa = arena.allocator(), .diag = &d };
    const file = try ps.parseFile();
    const kids = file.nodes[0].element.kids;
    try std.testing.expectEqual(@as(usize, 2), kids.len);
    try std.testing.expectEqualStrings("text_input", kids[0].element.tag.text(src));
    try std.testing.expectEqual(@as(usize, 1), kids[0].element.attrs.len);
    try std.testing.expectEqualStrings("id", kids[0].element.attrs[0].name.text(src));
    try std.testing.expectEqualStrings("menu_item", kids[1].element.tag.text(src));
    try std.testing.expectEqualStrings("Open", kids[1].element.kids[0].text.text(src));
}

test "raw content: `{`, `<` and `</styles>` inside `<style>` are text (the schema's raw_content)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "<div><style>a > b { color: red } /* </styles> */</style><script>if (a < b) { f() }</script></div>";
    var d: Diag = .{ .gpa = arena.allocator(), .file = "", .src = src };
    var ps: Parser = .{ .src = src, .gpa = arena.allocator(), .diag = &d };
    const file = try ps.parseFile();
    const kids = file.nodes[0].element.kids;
    try std.testing.expectEqual(@as(usize, 2), kids.len);
    try std.testing.expectEqualStrings("a > b { color: red } /* </styles> */", kids[0].element.kids[0].text.text(src));
    try std.testing.expectEqualStrings("if (a < b) { f() }", kids[1].element.kids[0].text.text(src));
}

test "script tags: `public`; with `component` it is an error; `module` names `boink migrate` (SCRIPT_MODULE_DESIGN 5, 6)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    {
        const src = "<script lang=\"roc\" component>\n</script>\n<script public lang=\"roc\">\nx = 1\n</script>\n";
        var d: Diag = .{ .gpa = a, .file = "", .src = src };
        var ps: Parser = .{ .src = src, .gpa = a, .diag = &d };
        const file = try ps.parseFile();
        try std.testing.expect(!file.scripts[0].module);
        try std.testing.expect(file.scripts[1].module);
        try std.testing.expectEqualStrings("public", file.scripts[1].word);
    }
    for ([_][2][]const u8{
        .{ "<script public component lang=\"roc\">\n</script>", "`component` on a `<script public>`: it goes on the normal script. Use two blocks, `<script lang=\"roc\" component>` and `<script public lang=\"roc\">`." },
        .{ "<script component module lang=\"roc\">\n</script>", "`<script module>` is `<script public>` now: run `boink migrate`." },
        .{ "<script lang=\"roc\">\n</script>\n<script module lang=\"roc\">\n</script>", "`<script module>` is `<script public>` now: run `boink migrate`." },
        .{ "<script public lang=\"roc\">\n</script><script public lang=\"roc\">\n</script>", "A second `<script public>`: one of each kind." },
        .{ "<script lang=\"roc\">\n</script><script lang=\"roc\">\n</script>", "A second `<script>`: one of each kind." },
    }) |c| {
        var d: Diag = .{ .gpa = a, .file = "", .src = c[0] };
        var ps: Parser = .{ .src = c[0], .gpa = a, .diag = &d };
        try std.testing.expectError(error.Reported, ps.parseFile());
        try std.testing.expectEqualStrings(c[1], d.items.items[0].body);
    }
}

test "`<script module>` in a plugin's output: the plugin's own text, or the user's through a run of its map (SCRIPT_MODULE_DESIGN 6)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const srcmap = @import("srcmap.zig");
    const src = "<script module lang=\"roc\">\nx = 1\n</script>\n<p>x</p>\n";
    const md = "Hi\n<script module lang=\"roc\">\nx = 1\n</script>\n";
    // The tag in a run of the map: the user wrote it. With an anchor only: the plugin did.
    for ([_][2][]const u8{
        .{ "# source Page.md\n1 1 2 1 27\n", "`<script module>` is `<script public>` now: run `boink migrate`." },
        .{ "# source Page.md\na 1 1 1 1\n", "The plugin `Markdown` writes `<script module>`: it must write `<script public>`." },
    }) |c| {
        const map = (try srcmap.parse(a, c[0])).?;
        var d: Diag = .{ .gpa = a, .file = ".boink/app/Page.boink", .src = src, .up = .{ .map = &map, .file = "app/Page.md", .src = md, .plugin = "Markdown" } };
        var ps: Parser = .{ .src = src, .gpa = a, .diag = &d };
        try std.testing.expectError(error.Reported, ps.parseFile());
        try std.testing.expectEqualStrings(c[1], d.items.items[0].body);
    }
}

test "match: cases with patterns and guards; `{:else}` and content before a case are errors (JF5)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "<div>{#match q}\n{:case Loading(url)}<p>{url}</p>{:case Failed(e) if n < 3}<i>{e}</i>{:case _}{/match}</div>";
    var d: Diag = .{ .gpa = arena.allocator(), .file = "", .src = src };
    var ps: Parser = .{ .src = src, .gpa = arena.allocator(), .diag = &d };
    const file = try ps.parseFile();
    const m = file.nodes[0].element.kids[0].match_;
    try std.testing.expectEqualStrings("q", m.e.span.text(src));
    try std.testing.expectEqual(@as(usize, 3), m.cases.len);
    try std.testing.expectEqualStrings("Loading(url)", m.cases[0].pat.span.text(src));
    try std.testing.expect(m.cases[0].guard == null);
    try std.testing.expectEqualStrings("Failed(e)", m.cases[1].pat.span.text(src));
    try std.testing.expectEqualStrings("n < 3", m.cases[1].guard.?.span.text(src));
    try std.testing.expectEqual(@as(usize, 1), m.cases[1].body.len);
    try std.testing.expectEqualStrings("_", m.cases[2].pat.span.text(src));
    try std.testing.expectEqual(@as(usize, 0), m.cases[2].body.len);
    for ([_][]const u8{ "{#match q}{:else}x{/match}", "{#match q}<p/>{:case A}{/match}", "{#match q}{/match}", "{#match q}{:case}x{/match}", "{#match q}{:then}x{/match}" }) |bad| {
        var d2: Diag = .{ .gpa = arena.allocator(), .file = "", .src = bad };
        var ps2: Parser = .{ .src = bad, .gpa = arena.allocator(), .diag = &d2 };
        try std.testing.expectError(error.Reported, ps2.parseFile());
    }
}

test "render: `{@render name()}` has no fallback; `{#render name(a)}{:else}...{/render}` has its body after {:else} as the fallback (SR1)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "<div>{@render children()}{#render header(t)}{:else}<b>T</b>{/render}{#render x()}{:else}{/render}</div>";
    var d: Diag = .{ .gpa = arena.allocator(), .file = "", .src = src };
    var ps: Parser = .{ .src = src, .gpa = arena.allocator(), .diag = &d };
    const file = try ps.parseFile();
    const kids = file.nodes[0].element.kids;
    try std.testing.expectEqual(@as(usize, 3), kids.len);
    try std.testing.expect(kids[0].render.fallback == null);
    const fb = kids[1].render.fallback.?;
    try std.testing.expectEqualStrings("b", fb[0].element.tag.text(src));
    try std.testing.expectEqualStrings("header(t)", kids[1].render.e.span.text(src));
    try std.testing.expectEqual(@as(usize, 0), kids[2].render.fallback.?.len);
    // Not a call, content before {:else}, no {:else}: errors.
    for ([_][]const u8{ "<div>{#render Foo.view}{:else}x{/render}</div>", "<div>{#render a()}<b/>{:else}x{/render}</div>", "<div>{#render a()}x{/render}</div>" }) |bad| {
        var d2: Diag = .{ .gpa = arena.allocator(), .file = "", .src = bad };
        var ps2: Parser = .{ .src = bad, .gpa = arena.allocator(), .diag = &d2 };
        try std.testing.expectError(error.Reported, ps2.parseFile());
    }
}

test "render: `{@render e key={k}}` splits the option from `e`; a bad option is RENDER (docs/RENDER_VALUE_DESIGN.md 3.1)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "<div>{@render View.view(doc) key={doc.id}}{@render a == b}{@render f({ x: 1 })}{@render Plain.view at p}</div>";
    var d: Diag = .{ .gpa = arena.allocator(), .file = "", .src = src };
    var ps: Parser = .{ .src = src, .gpa = arena.allocator(), .diag = &d };
    const file = try ps.parseFile();
    const kids = file.nodes[0].element.kids;
    try std.testing.expectEqualStrings("View.view(doc)", kids[0].render.e.span.text(src));
    try std.testing.expectEqual(@as(usize, 6), kids[0].render.e.toks.len);
    try std.testing.expectEqualStrings("doc.id", kids[0].render.key.?.span.text(src));
    try std.testing.expectEqual(@as(usize, 3), kids[0].render.key.?.toks.len);
    try std.testing.expectEqualStrings("a == b", kids[1].render.e.span.text(src));
    try std.testing.expect(kids[1].render.key == null);
    try std.testing.expectEqualStrings("f({ x: 1 })", kids[2].render.e.span.text(src));
    try std.testing.expectEqualStrings("Plain.view at p", kids[3].render.e.span.text(src));
    for ([_][]const u8{ "{@render}", "{@render  }", "{@render key={k}}", "{@render v key=k}", "{@render v key={}}", "{@render v key={ }}", "{@render v key={a} key={b}}", "{@render v id={a}}", "{@render v key={a} x}", "{@render v key={a} at p}" }) |bad| {
        var d2: Diag = .{ .gpa = arena.allocator(), .file = "", .src = bad };
        var ps2: Parser = .{ .src = bad, .gpa = arena.allocator(), .diag = &d2 };
        try std.testing.expectError(error.Reported, ps2.parseFile());
        try std.testing.expect(std.mem.indexOf(u8, d2.out.items, "RENDER") != null);
    }
}

/// A script with the body `body`, parsed; null when boink reports it (`d` has the message).
fn parseBody(a: std.mem.Allocator, body: []const u8, d: *Diag) !?File {
    const src = try std.fmt.allocPrint(a, "<script lang=\"roc\" component>{s}</script>\n<p></p>\n", .{body});
    d.* = .{ .gpa = a, .file = "C.boink", .src = src };
    var ps: Parser = .{ .src = src, .gpa = a, .diag = d };
    return ps.parseFile() catch |e| if (e == error.Reported) null else return e;
}

test "an indented script: the scan gives what it gives at column 0, at the places of the source" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "\t", "\t\t", "    ", " " }) |i| for ([_][]const u8{ "\n", "\r\n" }) |nl| {
        const lines = [_][]const u8{ "import /lib/A", "", "# A note.", "Binds : {", "\tcount : I64,", "}", "f : I64 -> I64", "f = |n|", "\tn", "", "s =", "\t\\\\a", "\t\\\\Binds : b" };
        var body: std.ArrayList(u8) = .empty;
        try body.appendSlice(a, nl);
        for (lines) |l| try body.print(a, "{s}{s}{s}", .{ if (l.len == 0) "" else i, l, nl });
        var d: Diag = undefined;
        const file = (try parseBody(a, body.items, &d)).?;
        const info = try scanScript(a, d.src, file.scripts[0].body);
        try std.testing.expectEqual(@as(usize, 1), info.imports.len);
        try std.testing.expectEqualStrings("import /lib/A", info.imports[0]);
        try std.testing.expectEqual(@as(usize, 1), info.aliases.len);
        try std.testing.expectEqualStrings("Binds", info.aliases[0].name);
        try std.testing.expectEqualStrings("count", (try recordFields(a, info.aliases[0].body)).?[0].name);
        try std.testing.expect(std.mem.startsWith(u8, d.src[info.aliases[0].at..], "Binds : {"));
        // The text is a part of the source, so a tool finds its place.
        try std.testing.expect(info.aliases[0].name.ptr == d.src[info.aliases[0].at..].ptr);
        try std.testing.expectEqual(@as(usize, 2), info.names.len);
        try std.testing.expectEqualStrings("f", info.names[0].text(d.src));
        try std.testing.expectEqualStrings("s", info.names[1].text(d.src));
        const flat = try outdent(a, d.src, file.scripts[0].body);
        try std.testing.expectEqual(d.src.len, flat.len);
        for (d.src, flat) |x, y| if (!std.ascii.isWhitespace(x)) try std.testing.expectEqual(x, y);
        try std.testing.expect((try outdent(a, flat, file.scripts[0].body)).ptr == flat.ptr);
    };
}

test "a definition on the line of the tag, after a space" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ " Binds : { n : I64 } ", " Binds : { n : I64 }\n", " Binds : { n : I64 }\n\tx = 1\n" }) |body| {
        var d: Diag = undefined;
        const file = (try parseBody(a, body, &d)).?;
        const info = try scanScript(a, d.src, file.scripts[0].body);
        try std.testing.expectEqualStrings("Binds", info.aliases[0].name);
        try std.testing.expectEqualStrings("{ n : I64 }", info.aliases[0].body);
        try std.testing.expectEqual(std.mem.count(u8, body, "x"), info.names.len);
    }
}

test "INDENTATION: a definition that does not start where the first one does" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Bad = struct { body: []const u8, line: u32, col: u32, this: []const u8, base: []const u8 };
    for ([_]Bad{
        .{ .body = "\nx = 1\n\tBinds : { n : I64 }\n", .line = 3, .col = 2, .this = "1 tab", .base = "no indentation" },
        .{ .body = "\n\tx = 1\nBinds : { n : I64 }\n", .line = 3, .col = 1, .this = "no indentation", .base = "1 tab" },
        .{ .body = "\n\tx = 1\n    y = 2\n", .line = 3, .col = 5, .this = "4 spaces", .base = "1 tab" },
        .{ .body = "\n  x = 1\n \ty = 2\n", .line = 3, .col = 3, .this = "tabs and spaces", .base = "2 spaces" },
        .{ .body = "\n  x = 1\n\n  # A note.\n    expect x == 1\n", .line = 5, .col = 5, .this = "4 spaces", .base = "2 spaces" },
        .{ .body = "\n\timport /lib/A\nimport /lib/B\n", .line = 3, .col = 1, .this = "no indentation", .base = "1 tab" },
        // A line that goes on with a definition.
        .{ .body = "\n\tBinds :\n    { n : I64 }\n", .line = 3, .col = 5, .this = "4 spaces", .base = "1 tab" },
    }) |c| {
        var d: Diag = undefined;
        try std.testing.expect((try parseBody(a, c.body, &d)) == null);
        const m = d.items.items[0];
        try std.testing.expectEqualStrings("INDENTATION", m.title);
        try std.testing.expectEqual([2]u32{ c.line, c.col }, [2]u32{ m.line, m.col });
        try std.testing.expectEqualStrings(try std.fmt.allocPrint(a, "This line starts with {s}, but the first definition of the script (line 2) starts with {s}. Give every definition of a script the same indentation: start this line with {s}.", .{ c.this, c.base, c.base }), m.body);
    }
    for ([_][]const u8{
        "",
        "\n",
        "\n\t\n",
        // Comments, blank lines and the lines of a multi-line string.
        "\n# A note.\n\tx =\n\\\\y = 1\n  \n    # z = 1\n\t\t\\\\z = 1\n\tw = 1\n",
        // Lines in brackets, also at column 0 and with other white space.
        "\n\tBinds : {\nn : I64,\n    m : I64,\n}\n\tf = |a| {\n        b = a\n        b\n    }\n",
        "\n\tT := [A, B].{\n\t\tis_eq : _\n\t\tname = |t| match t {\n\t\t\tA => \"${if x { \"}\" } else { \"{\" }}\"\n\t\t\tB => \"b\"\n\t\t}\n\t}\n\tx = 1\n",
        "\n\tx = 1\n\t\t+ 2\n\ty = 1\n\t-1\n",
        // It does not lex: Roc reports it.
        "\n\tx = \"\n  y = 1\n",
    }) |body| {
        var d: Diag = undefined;
        if ((try parseBody(a, body, &d)) == null) {
            std.debug.print("{s}\n{s}", .{ body, d.out.items });
            return error.TestUnexpectedResult;
        }
    }
}
