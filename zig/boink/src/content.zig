//! MW1: content-model warnings of the html schema (docs/TEMPLATES_DESIGN.md 7). A template
//! writes its nesting as it is, and the web runtime and Blitz mount it as written. The
//! browser's HTML parser, which reads a server-rendered page, changes some nestings: it
//! moves text out of a table, ends a `p` before a `div`, drops a `td` outside a `tr`. The
//! page then has another tree than the template, and its hydration falls back to a full
//! mount. Each such nesting is a warning, from the `content` tables of the schema
//! (`packages/html/boink.zon`), so DVUI and macOS have none.
//!
//! One walk over `parse.Node` with the element ancestors: blocks (`{#if}`, `{#each}`,
//! `{#key}`, `{#await}`) are transparent, a `{@render}` of a snippet checks the snippet's body
//! in the place of the render, and a component use checks the component's root nodes in the
//! place of the use (reported at the use). The roots of a component template have an
//! unknown parent, so no rule about the parent applies to them; its inner elements are
//! checked in its own file. boink runs it with `checkUses` (main.zig), the language server
//! as you type (lsp_analyze.zig).
//!
//! `checkNesting` is apart from these warnings: the `nest` rules of a platform's schema
//! (docs/BOINK_SCHEMA.md 30), which gen reports as the error NESTING.

const std = @import("std");
const parse = @import("parse.zig");
const schemam = @import("schema.zig");
const scopem = @import("scope.zig");
const diagm = @import("diag.zig");
const Allocator = std.mem.Allocator;

/// One warning: the source range it is about, its title and its sentence.
pub const Warning = struct {
    start: u32,
    end: u32,
    title: []const u8,
    message: []const u8,
};

/// The title of the warning of a nesting rule's `count`; its other problems are errors.
pub const child_count_title = "CHILD COUNT";

const full_mount = "so the hydration of a server-rendered page falls back to a full mount";

const Walk = struct {
    a: Allocator,
    sc: *const schemam.Schema,
    cm: *const schemam.Content,
    src: []const u8,
    file: parse.File,
    comps: scopem.Components,
    /// The element ancestors, outermost first.
    stack: std.ArrayList(*const parse.Element) = .empty,
    /// For each ancestor: it is an SVG or MathML element (foreign content).
    fstack: std.ArrayList(bool) = .empty,
    /// The parent of the outermost node is not known: the root of a component template, a
    /// snippet's body checked where it is defined.
    open: bool = false,
    /// A component use: its tag, where the warnings of its root nodes go.
    via: ?*const parse.Element = null,
    /// The source of the nodes walked (a component's own text at its use).
    text: []const u8,
    /// The snippets being expanded (a recursive render stops).
    rendering: std.ArrayList([]const u8) = .empty,
    out: *std.ArrayList(Warning),

    /// The tag of a node being walked (in `text`: a component's own at its use).
    fn tagOf(w: *Walk, el: *const parse.Element) []const u8 {
        return el.tag.text(w.text);
    }

    /// The tag of an ancestor: the ancestors are in the template's own `src` (the inner
    /// elements of a component are not walked at its use).
    fn ancTag(w: *Walk, el: *const parse.Element) []const u8 {
        return el.tag.text(w.src);
    }

    fn warn(w: *Walk, start: u32, end: u32, title: []const u8, comptime fmt: []const u8, args: anytype) !void {
        var msg = try std.fmt.allocPrint(w.a, fmt, args);
        var s = start;
        var e = end;
        if (w.via) |u| {
            msg = try std.fmt.allocPrint(w.a, "`<{s}>` has a root node that the parser changes here: {s}", .{ u.tag.text(w.src), msg });
            s = u.tag.start;
            e = u.tag.end;
        }
        for (w.out.items) |x| if (x.start == s and std.mem.eql(u8, x.title, title) and std.mem.eql(u8, x.message, msg)) return;
        try w.out.append(w.a, .{ .start = s, .end = e, .title = title, .message = msg });
    }

    /// The nearest element ancestor; null: the page's body (or, when `open`, not known).
    fn parent(w: *Walk) ?*const parse.Element {
        return if (w.stack.items.len > 0) w.stack.items[w.stack.items.len - 1] else null;
    }

    /// A place line: ` (Foo.boink:3:5)` of an ancestor, when it is in this file.
    fn at(w: *Walk, el: *const parse.Element) ![]const u8 {
        if (w.via != null) return "";
        const lc = diagm.lineCol(w.src, el.open);
        return std.fmt.allocPrint(w.a, " (line {d})", .{lc.line});
    }

    /// An element with this tag here is an SVG or MathML element: it is `svg` or `math`, or
    /// its parent is one and not an HTML integration point (`foreignObject`, `mtext`).
    fn foreignHere(w: *Walk, tag: []const u8) bool {
        if (has(w.cm.foreign, tag)) return true;
        const n = w.stack.items.len;
        if (n == 0) return false;
        return w.fstack.items[n - 1] and !has(w.cm.integration, w.ancTag(w.stack.items[n - 1]));
    }

    /// The parent is an HTML element of `text_only` (an SVG `title` is not).
    fn textParent(w: *Walk) ?*const parse.Element {
        const n = w.stack.items.len;
        if (n == 0 or w.fstack.items[n - 1]) return null;
        const p = w.stack.items[n - 1];
        return if (has(w.cm.text_only, w.ancTag(p))) p else null;
    }

    fn nodes(w: *Walk, ns: []const parse.Node) Allocator.Error!void {
        for (ns) |*n| try w.node(n, ns);
    }

    fn node(w: *Walk, n: *const parse.Node, siblings: []const parse.Node) Allocator.Error!void {
        switch (n.*) {
            .element => |*el| try w.element(el),
            .text => |t| {
                const raw = t.text(w.text);
                if (std.mem.trim(u8, raw, " \t\r\n").len == 0) return;
                const p = w.parent() orelse return;
                if (w.cm.tableOf(w.ancTag(p)) != null) {
                    const lead = raw.len - std.mem.trimStart(u8, raw, " \t\r\n").len;
                    try w.warn(t.start + @as(u32, @intCast(lead)), t.end, "TABLE CONTENT", "Text directly in `<{s}>`{s}: the browser's HTML parser moves it out of the table (foster parenting), " ++ full_mount ++ ". On Blitz the text is shown in an anonymous table cell (and row), as the web shows a table that the DOM API builds. Put it in a `<td>`, `<th>` or `<caption>`.", .{ w.ancTag(p), try w.at(p) });
                }
            },
            .expr => |e| {
                const p = w.parent() orelse return;
                const tag = w.ancTag(p);
                if (w.cm.tableOf(tag) != null) {
                    try w.warn(e.span.start - 1, e.span.end + 1, "TABLE CONTENT", "The text hole `{{{s}}}` directly in `<{s}>`{s}: the browser's HTML parser moves its text out of the table (foster parenting), " ++ full_mount ++ ". On Blitz the text is shown in an anonymous table cell (and row), as the web shows a table that the DOM API builds. Put it in a `<td>`, `<th>` or `<caption>`.", .{ w.text[e.span.start..e.span.end], tag, try w.at(p) });
                } else if (w.textParent() != null and !lone(w.text, siblings)) {
                    try w.warn(e.span.start - 1, e.span.end + 1, "TEXT ELEMENT", "The text hole `{{{s}}}` in `<{s}>`{s} with other content: the browser's HTML parser reads the content of `<{s}>` as text: the markers between the parts show as text, " ++ full_mount ++ ". Make the whole content one text hole: `<{s}>{{\"Hi ${{name}}\"}}</{s}>`.", .{ w.text[e.span.start..e.span.end], tag, try w.at(p), tag, tag, tag });
                }
            },
            .if_ => |x| {
                try w.blockIn("{#if}", x.open);
                for (x.arms) |arm| try w.nodes(arm.body);
                if (x.else_) |e| try w.nodes(e);
            },
            .each => |x| {
                try w.blockIn("{#each}", x.open);
                try w.nodes(x.body);
                if (x.else_) |e| try w.nodes(e);
            },
            .key => |x| {
                try w.blockIn("{#key}", x.open);
                try w.nodes(x.body);
            },
            .await_ => |x| {
                try w.blockIn("{#await}", x.open);
                try w.nodes(x.pending);
                if (x.then_) |pt| try w.nodes(pt.body);
                if (x.catch_) |pt| try w.nodes(pt.body);
            },
            .match_ => |x| {
                try w.blockIn("{#match}", x.open);
                for (x.cases) |cs| try w.nodes(cs.body);
            },
            .render => |x| {
                try w.blockIn("{@render}", x.open);
                if (w.via != null) return;
                const toks = x.e.toks;
                if (toks.len == 0 or toks[0].kind != .lower) return;
                const name = w.text[toks[0].start..toks[0].end];
                for (w.rendering.items) |r| if (std.mem.eql(u8, r, name)) return;
                const body = snippetBody(w.text, w.file.nodes, name) orelse return;
                try w.rendering.append(w.a, name);
                defer _ = w.rendering.pop();
                try w.nodes(body);
            },
            // A snippet's body is checked where it is rendered, and once where it is
            // defined, with a parent that is not known.
            .snippet => |x| {
                const saved_stack = w.stack;
                const saved_fstack = w.fstack;
                const saved_open = w.open;
                w.stack = .empty;
                w.fstack = .empty;
                w.open = true;
                defer {
                    w.stack = saved_stack;
                    w.fstack = saved_fstack;
                    w.open = saved_open;
                }
                try w.nodes(x.body);
            },
            .const_ => {},
        }
    }

    /// A block or a render directly in a text element: its markers are text there.
    fn blockIn(w: *Walk, what: []const u8, pos: u32) !void {
        const p = w.textParent() orelse return;
        const tag = w.ancTag(p);
        try w.warn(pos, pos + 1, "TEXT ELEMENT", "`{s}` in `<{s}>`{s}: the browser's HTML parser reads the content of `<{s}>` as text: the block's markers show as text, " ++ full_mount ++ ". Make the whole content one text hole: `<{s}>{{if c \"a\" else \"b\"}}</{s}>`.", .{ what, tag, try w.at(p), tag, tag, tag });
    }

    fn element(w: *Walk, el: *const parse.Element) Allocator.Error!void {
        const tag = w.tagOf(el);
        if (std.mem.startsWith(u8, tag, "boink:")) return;
        if (scopem.isComponentTag(tag)) return w.component(el);
        const s = el.tag.start;
        const e = el.tag.end;
        const p = w.parent();
        const ptag = if (p) |x| w.ancTag(x) else "";
        const known = p != null or !w.open;
        // Table content (foster parenting).
        if (p != null) if (w.cm.tableOf(ptag)) |kids| if (!has(kids, tag))
            try w.warn(s, e, "TABLE CONTENT", "`<{s}>` directly in `<{s}>`{s}: the browser's HTML parser moves it out of the table (foster parenting), " ++ full_mount ++ ". On Blitz it is shown in an anonymous table cell (and row), as the web shows a table that the DOM API builds. In `<{s}>` go {s}.", .{ tag, ptag, try w.at(p.?), ptag, try schemam.listText(w.a, kids, "<", ">") });
        // A table part outside its parent.
        if (known) if (w.cm.partOf(tag)) |parents| if (!has(parents, ptag))
            try w.warn(s, e, "TABLE PART", "`<{s}>` {s}: the browser's HTML parser drops the tag `<{s}>` when it is not in {s}, " ++ full_mount ++ ".", .{ tag, if (p) |x| try std.fmt.allocPrint(w.a, "in `<{s}>`{s}", .{ ptag, try w.at(x) }) else "at the root of the page", tag, try orList(w.a, parents) });
        // Nesting the parser closes or breaks.
        for (w.cm.nesting) |*r| if (has(r.tags, tag)) {
            var k = w.stack.items.len;
            while (k > 0) {
                k -= 1;
                const anc = w.stack.items[k];
                const at_ = w.ancTag(anc);
                if (has(r.in, at_)) {
                    try w.nested(r, el, anc);
                    break;
                }
                if (r.direct or has(r.stop, at_) or (r.stop_at_tags and has(r.tags, at_))) break;
                if (r.stop_special and has(w.cm.special, at_) and !has(r.pass, at_)) break;
            }
        };
        if (has(w.cm.ignored, tag))
            try w.warn(s, e, "IGNORED ELEMENT", "`<{s}>` in a template: the browser's HTML parser ignores the tag `<{s}>` in the content of a page, " ++ full_mount ++ ". Leave it out: the shell of the page has the `<html>`, `<head>` and `<body>`.", .{ tag, tag });
        if (w.textParent() != null)
            try w.warn(s, e, "TEXT ELEMENT", "`<{s}>` in `<{s}>`{s}: the browser's HTML parser reads the content of `<{s}>` as text: the element shows as its markup, " ++ full_mount ++ ". Write text only in `<{s}>`.", .{ tag, ptag, try w.at(p.?), ptag, ptag });
        if (has(w.cm.rest_is_text, tag))
            try w.warn(s, e, "TEXT ELEMENT", "`<{s}>`: the browser's HTML parser reads all of the page after `<{s}>` as text, also the page's scripts and data, " ++ full_mount ++ ". Use a `<pre>`.", .{ tag, tag });
        const in_foreign = w.foreignHere(tag);
        if (!in_foreign) try w.names(el, tag);
        // The leading newline of `pre`, `listing`, `textarea`.
        if (!in_foreign and has(w.cm.newline, tag) and el.kids.len > 0 and el.kids[0] == .text) {
            const t = el.kids[0].text;
            const raw = t.text(w.text);
            if (raw.len > 0 and (raw[0] == '\n' or (raw.len > 1 and raw[0] == '\r' and raw[1] == '\n')))
                try w.warn(s, e, "LEADING NEWLINE", "`<{s}>` starts with a newline: the browser's HTML parser drops the first newline of a `<{s}>`, " ++ full_mount ++ ". Start the content on the line of `<{s}>`.", .{ tag, tag, tag });
        }
        if (w.via == null and !in_foreign and std.mem.eql(u8, tag, "a") and w.clickableAnchor(el))
            try w.warn(s, e, "CLICKABLE LINK", "`<a>` has a click handler and no `href`. A browser gives it a link named from its text, and so do the web runtime and Blitz (AX3), but it is not followed with Enter on every host, and it is not listed among the links of a document. Use a `<button>` for an action, or an `<a href>` for navigation.", .{});
        if (w.via != null) return; // a component's inner elements: in its own file
        try w.stack.append(w.a, el);
        try w.fstack.append(w.a, in_foreign);
        defer {
            _ = w.stack.pop();
            _ = w.fstack.pop();
        }
        try w.nodes(el.kids);
    }

    fn nested(w: *Walk, r: *const schemam.Nesting, el: *const parse.Element, anc: *const parse.Element) !void {
        const tag = w.tagOf(el);
        const s = el.tag.start;
        const e = el.tag.end;
        const atag = w.ancTag(anc);
        const where = try w.at(anc);
        switch (r.rule) {
            .implied_end => try w.warn(s, e, "IMPLIED END", "`<{s}>` in `<{s}>`{s}: the browser's HTML parser ends the `<{s}>` before a `<{s}>` and makes an empty `<{s}>` of its end tag, " ++ full_mount ++ ". Use a `<div>` for the outer element, or a phrasing element (`<span>`) for the inner one.", .{ tag, atag, where, atag, tag, atag }),
            .same => try w.warn(s, e, "NESTED ELEMENT", "`<{s}>` in `<{s}>`{s}: the browser's HTML parser does not nest these, it ends the outer `<{s}>` first (or drops the inner tag), " ++ full_mount ++ ". Put them next to each other.", .{ tag, atag, where, atag }),
            .breakout => try w.warn(s, e, "FOREIGN CONTENT", "`<{s}>` in `<{s}>`{s}: the browser's HTML parser ends the `<{s}>` before the HTML element `<{s}>`, " ++ full_mount ++ ". Put HTML in a `<foreignObject>`, or next to the `<{s}>`.", .{ tag, atag, where, atag, tag, atag }),
        }
    }

    /// Tag and attribute names that the HTML parser folds or renames, outside `svg` and `math`.
    fn names(w: *Walk, el: *const parse.Element, tag: []const u8) !void {
        const s = el.tag.start;
        const e = el.tag.end;
        for (w.cm.renamed) |r| if (std.mem.eql(u8, r.from, tag))
            try w.warn(s, e, "FOLDED NAME", "`<{s}>`: the browser's HTML parser makes it `<{s}>`, and the web runtime and Blitz keep `<{s}>`, " ++ full_mount ++ ". Write `<{s}>`.", .{ tag, r.to, tag, r.to });
        if (hasUpper(tag))
            try w.warn(s, e, "FOLDED NAME", "`<{s}>`: the browser's HTML parser lowercases the tags of HTML elements, so the server-rendered page has `<{s}>`; Blitz keeps `<{s}>`, which no style or element rule knows. Write `<{s}>`.", .{ tag, try lower(w.a, tag), tag, try lower(w.a, tag) });
        for (el.attrs, 0..) |at_, i| {
            if (at_.form != .plain) continue;
            const name = at_.name.text(w.text);
            if (hasUpper(name))
                try w.warn(at_.name.start, at_.name.end, "FOLDED NAME", "`{s}`: the browser's HTML parser and the web runtime lowercase the attribute names of HTML elements, so the page has `{s}`; Blitz keeps `{s}`. Write `{s}`.", .{ name, try lower(w.a, name), name, try lower(w.a, name) });
            if (w.joined(name)) continue;
            for (el.attrs[0..i]) |b| {
                if (b.form != .plain or !std.ascii.eqlIgnoreCase(b.name.text(w.text), name)) continue;
                try w.warn(at_.name.start, at_.name.end, "FOLDED NAME", "`{s}` a second time on `<{s}>`: the browser's HTML parser keeps the first, and the web runtime and Blitz set both, so the last wins. Write it once.", .{ name, tag });
                break;
            }
        }
    }

    /// LN1: an `<a>` with a click handler (`onclick`, `onclick|once`), no `href` and no `role`.
    fn clickableAnchor(w: *Walk, el: *const parse.Element) bool {
        var click = false;
        for (el.attrs) |at_| switch (at_.form) {
            .plain => {
                const name = at_.name.text(w.text);
                if (std.ascii.eqlIgnoreCase(name, "href") or std.ascii.eqlIgnoreCase(name, "role")) return false;
            },
            .on => if (std.mem.eql(u8, at_.arg.text(w.text), "click")) {
                click = true;
            },
            .directive => {},
        };
        return click;
    }

    /// boink joins the plain attributes of this name (`class`): not a duplicate.
    fn joined(w: *Walk, name: []const u8) bool {
        for (w.sc.directives) |d| if (d.join and std.mem.eql(u8, d.name, name)) return true;
        return false;
    }

    /// The root nodes of a component, checked in the place of its use.
    fn component(w: *Walk, el: *const parse.Element) Allocator.Error!void {
        if (w.via != null) return;
        const ctext = (try w.comps.find(w.a, el.tag.text(w.text)) orelse return).src;
        var d: diagm.Diag = .{ .gpa = w.a, .file = "", .src = ctext };
        var ps: parse.Parser = .{ .src = ctext, .gpa = w.a, .diag = &d, .schema = w.sc };
        const f = ps.parseFile() catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Reported => return,
        };
        const saved_text = w.text;
        const saved_file = w.file;
        w.via = el;
        w.text = ctext;
        w.file = f;
        defer {
            w.via = null;
            w.text = saved_text;
            w.file = saved_file;
        }
        for (f.nodes) |*n| switch (n.*) {
            .snippet => {},
            else => try w.node(n, f.nodes),
        };
    }
};

/// A text hole that is the only content of its element (white space aside).
fn lone(src: []const u8, siblings: []const parse.Node) bool {
    var holes: usize = 0;
    for (siblings) |n| switch (n) {
        .expr => holes += 1,
        .text => |t| if (std.mem.trim(u8, t.text(src), " \t\r\n").len > 0) return false,
        .const_ => {},
        else => return false,
    };
    return holes == 1;
}

fn snippetBody(src: []const u8, ns: []const parse.Node, name: []const u8) ?[]const parse.Node {
    for (ns) |n| switch (n) {
        .snippet => |s| {
            if (std.mem.eql(u8, s.name.text(src), name)) return s.body;
            if (snippetBody(src, s.body, name)) |b| return b;
        },
        .element => |el| if (snippetBody(src, el.kids, name)) |b| return b,
        else => {},
    };
    return null;
}

/// `` `<a>` ``, `` `<a>` or `<b>` ``, `` `<a>`, `<b>` or `<c>` ``.
fn orList(a: Allocator, tags: []const []const u8) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    for (tags, 0..) |t, k| try o.print(a, "{s}`<{s}>`", .{ if (k == 0) "" else if (k + 1 == tags.len) " or " else ", ", t });
    return o.items;
}

fn has(list: []const []const u8, name: []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, x, name)) return true;
    return false;
}

fn hasUpper(s: []const u8) bool {
    for (s) |c| if (std.ascii.isUpper(c)) return true;
    return false;
}

fn lower(a: Allocator, s: []const u8) ![]const u8 {
    const o = try a.alloc(u8, s.len);
    return std.ascii.lowerString(o, s);
}

/// The walk of `checkNesting`, with the same transparency as `Walk`.
const NestWalk = struct {
    a: Allocator,
    sc: *const schemam.Schema,
    /// The components for the tags of `text`.
    comps: ?scopem.Components,
    /// The template's source: the places of the problems.
    src: []const u8,
    /// The file walked: the template's, or at a use a component's own.
    text: []const u8,
    file_nodes: []const parse.Node,
    /// The element ancestors, outermost first; null: a place whose parent is not known
    /// (the root of a component, a snippet's body, the content of a use).
    up: std.ArrayList(?[]const u8) = .empty,
    /// The outermost component use being checked: its root nodes' problems go there.
    via: ?*const parse.Element = null,
    /// The names of the snippets and the keys of the components being expanded (a recursion stops).
    expanding: std.ArrayList([]const u8) = .empty,
    out: *std.ArrayList(Warning),

    fn rule(w: *NestWalk, tag: []const u8) ?*const schemam.Nest {
        for (w.sc.nest) |*r| if (std.mem.eql(u8, r.tag, tag)) return r;
        return null;
    }

    fn parent(w: *NestWalk) ?[]const u8 {
        return if (w.up.items.len > 0) w.up.items[w.up.items.len - 1] else null;
    }

    fn report(w: *NestWalk, start: u32, end: u32, comptime fmt: []const u8, args: anytype) !void {
        var msg = try std.fmt.allocPrint(w.a, fmt, args);
        var s = start;
        var e = end;
        if (w.via) |u| {
            msg = try std.fmt.allocPrint(w.a, "`<{s}>` has a root node that does not go here. {s}", .{ u.tag.text(w.src), msg });
            s = u.tag.start;
            e = u.tag.end;
        }
        for (w.out.items) |x| if (x.start == s and std.mem.eql(u8, x.message, msg)) return;
        try w.out.append(w.a, .{ .start = s, .end = e, .title = "NESTING", .message = msg });
    }

    fn nodes(w: *NestWalk, ns: []const parse.Node) Allocator.Error!void {
        for (ns) |*n| try w.node(n);
    }

    fn node(w: *NestWalk, n: *const parse.Node) Allocator.Error!void {
        switch (n.*) {
            .element => |*el| try w.element(el),
            .text => |t| {
                const raw = t.text(w.text);
                const lead = raw.len - std.mem.trimStart(u8, raw, " \t\r\n").len;
                if (lead < raw.len) try w.textChild(t.start + @as(u32, @intCast(lead)), t.end);
            },
            .expr => |e| try w.textChild(e.span.start - 1, e.span.end + 1),
            .if_ => |x| {
                for (x.arms) |arm| try w.nodes(arm.body);
                if (x.else_) |e| try w.nodes(e);
            },
            .each => |x| {
                try w.nodes(x.body);
                if (x.else_) |e| try w.nodes(e);
            },
            .key => |x| try w.nodes(x.body),
            .await_ => |x| {
                try w.nodes(x.pending);
                if (x.then_) |pt| try w.nodes(pt.body);
                if (x.catch_) |pt| try w.nodes(pt.body);
            },
            .match_ => |x| for (x.cases) |cs| try w.nodes(cs.body),
            .render => |x| {
                const toks = x.e.toks;
                if (toks.len == 0 or toks[0].kind != .lower) return;
                const name = w.text[toks[0].start..toks[0].end];
                const body = snippetBody(w.text, w.file_nodes, name) orelse return;
                if (has(w.expanding.items, name)) return;
                try w.expanding.append(w.a, name);
                defer _ = w.expanding.pop();
                try w.nodes(body);
            },
            // Where it is rendered it is checked in place; here, what is inside it.
            .snippet => |x| {
                const saved = w.up;
                w.up = .empty;
                defer w.up = saved;
                try w.up.append(w.a, null);
                try w.nodes(x.body);
            },
            .const_ => {},
        }
    }

    /// Text or a text hole, which an element with `kids` does not take.
    fn textChild(w: *NestWalk, start: u32, end: u32) !void {
        const p = w.parent() orelse return;
        const r = w.rule(p) orelse return;
        const kids = r.kids orelse return;
        try w.report(start, end, "Text in `<{s}>`: {s} In `<{s}>` go only {s}.", .{ p, r.doc, p, try orList(w.a, kids) });
    }

    fn element(w: *NestWalk, el: *const parse.Element) Allocator.Error!void {
        const tag = el.tag.text(w.text);
        if (std.mem.startsWith(u8, tag, "boink:")) return;
        if (scopem.isComponentTag(tag)) return w.component(el);
        try w.place(el, tag);
        if (w.via != null) return; // a component's inner elements: in its own file
        try w.childCount(el, tag);
        try w.childOrder(el, tag);
        try w.up.append(w.a, tag);
        defer _ = w.up.pop();
        try w.nodes(el.kids);
    }

    /// The rules of `tag` and of its parent, for `el` here; the first broken one.
    fn place(w: *NestWalk, el: *const parse.Element, tag: []const u8) !void {
        const s = el.tag.start;
        const e = el.tag.end;
        const at_root = w.up.items.len == 0;
        const p = w.parent();
        if (w.rule(tag)) |r| {
            if (r.parents) |parents| {
                if (parents.len == 0) {
                    if (p) |x| return w.report(s, e, "`<{s}>` in `<{s}>`: {s} It goes at the root of the template, in no element.", .{ tag, x, r.doc });
                } else if (at_root) {
                    return w.report(s, e, "`<{s}>` at the root of the template: {s} It goes in {s}.", .{ tag, r.doc, try orList(w.a, parents) });
                } else if (p) |x| if (!has(parents, x))
                    return w.report(s, e, "`<{s}>` in `<{s}>`: {s} It goes in {s}.", .{ tag, x, r.doc, try orList(w.a, parents) });
            }
            for (w.up.items) |up| if (up) |x| if (has(r.not_within, x))
                return w.report(s, e, "`<{s}>` inside `<{s}>`: {s} It cannot be inside {s}.", .{ tag, x, r.doc, try orList(w.a, r.not_within) });
        }
        const x = p orelse return;
        const r = w.rule(x) orelse return;
        const kids = r.kids orelse return;
        if (!has(kids, tag)) try w.report(s, e, "`<{s}>` in `<{s}>`: {s} In `<{s}>` go only {s}.", .{ tag, x, r.doc, x, try orList(w.a, kids) });
    }

    /// The warning of a `count` rule: more `count.tag` children than `max` are written, or,
    /// with no block or component that can add one, fewer than `min`.
    fn childCount(w: *NestWalk, el: *const parse.Element, tag: []const u8) !void {
        const r = w.rule(tag) orelse return;
        const c = r.count orelse return;
        var written: u32 = 0;
        var more = false;
        for (el.kids) |kid| switch (kid) {
            .element => |k| {
                const name = k.tag.text(w.text);
                if (scopem.isComponentTag(name)) more = true else if (std.mem.eql(u8, name, c.tag)) written += 1;
            },
            .text, .const_ => {},
            else => more = true,
        };
        if (written <= c.max and (more or written >= c.min)) return;
        const msg = try std.fmt.allocPrint(w.a, "`<{s}>` with {d} `<{s}>` children: {s} It takes {d} to {d}, and the app stops when it shows another number.", .{ tag, written, c.tag, r.doc, c.min, c.max });
        try w.out.append(w.a, .{ .start = el.tag.start, .end = el.tag.end, .title = child_count_title, .message = msg });
    }

    /// The `first` rules of the children of `el`: a child whose rule has `first` after
    /// another child (white space, `{@const}` and snippets aside) is NESTING.
    fn childOrder(w: *NestWalk, el: *const parse.Element, tag: []const u8) !void {
        var other = false;
        for (el.kids) |kid| switch (kid) {
            .element => |k| {
                const name = k.tag.text(w.text);
                const r = w.rule(name) orelse {
                    other = true;
                    continue;
                };
                if (!r.first) {
                    other = true;
                } else if (other) {
                    try w.report(k.tag.start, k.tag.end, "`<{s}>` after another child of `<{s}>`: {s} It goes before the other children.", .{ name, tag, r.doc });
                }
            },
            .text => |t| if (std.mem.trim(u8, t.text(w.text), " \t\r\n").len > 0) {
                other = true;
            },
            .const_, .snippet => {},
            else => other = true,
        };
    }

    /// A component use: its root nodes in the place of the use, and the content of the
    /// use in a place whose parent is not known.
    fn component(w: *NestWalk, el: *const parse.Element) Allocator.Error!void {
        const name = el.tag.text(w.text);
        if (w.via == null) {
            try w.up.append(w.a, null);
            defer _ = w.up.pop();
            try w.nodes(el.kids);
        }
        const comps = w.comps orelse return;
        const found = try comps.find(w.a, name) orelse return;
        if (has(w.expanding.items, found.key)) return;
        const ctext = found.src;
        var d: diagm.Diag = .{ .gpa = w.a, .file = "", .src = ctext };
        var ps: parse.Parser = .{ .src = ctext, .gpa = w.a, .diag = &d, .schema = w.sc };
        const f = ps.parseFile() catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Reported => return, // the component's own compile says it
        };
        try w.expanding.append(w.a, found.key);
        const saved_text = w.text;
        const saved_nodes = w.file_nodes;
        const saved_via = w.via;
        if (w.via == null) w.via = el;
        w.text = ctext;
        w.file_nodes = f.nodes;
        w.comps = found.inside;
        defer {
            _ = w.expanding.pop();
            w.comps = comps;
            w.text = saved_text;
            w.file_nodes = saved_nodes;
            w.via = saved_via;
        }
        for (f.nodes) |*n| if (n.* != .snippet) try w.node(n);
    }
};

/// The places of a template (`file`, parsed from `src`) that break a `nest` rule of the
/// schema, in the order of the template. `open_root`: the parent of the template's root is
/// not known (a component or a route file). `comps`: null checks no component's roots.
pub fn checkNesting(a: Allocator, sc: *const schemam.Schema, src: []const u8, file: parse.File, comps: ?scopem.Components, open_root: bool) Allocator.Error![]const Warning {
    if (sc.nest.len == 0) return &.{};
    var out: std.ArrayList(Warning) = .empty;
    var w: NestWalk = .{ .a = a, .sc = sc, .comps = comps, .src = src, .text = src, .file_nodes = file.nodes, .out = &out };
    if (open_root) try w.up.append(a, null);
    try w.nodes(file.nodes);
    return out.items;
}

/// The content-model warnings of a template (`file`, parsed from `src`), in source order.
/// None when the schema has no `content` tables.
pub fn check(a: Allocator, sc: *const schemam.Schema, src: []const u8, file: parse.File, comps: scopem.Components) Allocator.Error![]const Warning {
    const cm = if (sc.content) |*c| c else return &.{};
    var out: std.ArrayList(Warning) = .empty;
    var w: Walk = .{ .a = a, .sc = sc, .cm = cm, .src = src, .text = src, .file = file, .comps = comps, .out = &out };
    for (file.scripts) |s| if (s.component) {
        w.open = true;
    };
    try w.nodes(file.nodes);
    std.sort.insertion(Warning, out.items, {}, struct {
        fn lt(_: void, x: Warning, y: Warning) bool {
            return x.start < y.start;
        }
    }.lt);
    return out.items;
}
