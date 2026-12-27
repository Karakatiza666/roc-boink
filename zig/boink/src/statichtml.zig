//! Static text kept out of Roc in the export program (E7, docs/design/static-export-design.md
//! 7.3): the program is made of the views of all pages, and Roc's time grows with their text. So gen
//! writes each largest subtree with no hole as one placeholder, an empty `<wbr>` with the name of the
//! part, and its HTML goes here. boink prints it with the rules of `View.render_page` and puts it into
//! the pages that the program gives (`expand`). The files are the same to the byte.
//!
//! The parts are in a file of their own (`write`, `read`), beside the program. A change of static text
//! changes that file and in the generated modules only comments (`codeHash`).
//!
//! What the printer must do as Roc does is in tables that both are tested on: hostlib/test/ markup.txt,
//! names.txt, urls.txt and static.txt (tests/unit/StaticHtmlTests.roc).

const std = @import("std");
const Allocator = std.mem.Allocator;
const eql = std.mem.eql;
const ascii = std.ascii;
const names = @import("names");
const urls = @import("urls");
const parse = @import("parse.zig");
const staticm = @import("static.zig");

const E = Allocator.Error;

/// A tree with no hole, as the program's `View` has it: the rows of a table are in a `tbody`.
pub const Node = union(enum) {
    text: []const u8,
    el: El,

    pub const El = struct { tag: []const u8, attrs: []const Attr = &.{}, kids: []const Node = &.{} };
};
pub const Attr = struct { name: []const u8, value: []const u8 };

/// The namespace of a place (`View.ns_of`). `any`: not known, the root of a component.
pub const Ns = enum {
    any,
    html,
    svg,
    math,

    /// That of an element `tag` in this place.
    pub fn of(ns: Ns, tag: []const u8) Ns {
        return if (eql(u8, tag, "svg")) .svg else if (eql(u8, tag, "math")) .math else ns;
    }

    /// That of the children of an element `tag` of this namespace (`View.kids_ns`).
    pub fn kids(ns: Ns, tag: []const u8) Ns {
        const back: []const []const u8 = switch (ns) {
            .any => &.{ "foreignObject", "desc", "title", "mi", "mo", "mn", "ms", "mtext" },
            .html => &.{},
            .svg => &.{ "foreignObject", "desc", "title" },
            .math => &.{ "mi", "mo", "mn", "ms", "mtext" },
        };
        if (!inList(back, tag)) return ns;
        return if (ns == .any) .any else .html;
    }
};

fn inList(list: []const []const u8, s: []const u8) bool {
    for (list) |x| if (eql(u8, x, s)) return true;
    return false;
}

fn inListAnyCase(list: []const []const u8, s: []const u8) bool {
    for (list) |x| if (ascii.eqlIgnoreCase(x, s)) return true;
    return false;
}

// ---- the printer ----

const voids = [_][]const u8{ "area", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr" };

/// `style` and `script`: their text is printed as it is, in HTML.
pub fn isRawText(tag: []const u8) bool {
    return inListAnyCase(&.{ "style", "script" }, tag);
}

/// What the page has of these depends on what is around them, or in them, in Roc: a form field's
/// value, the option that is selected. And a script in a view value (`View.stateless`) is dropped. They
/// stay in the program, with all that is in them.
pub fn stays(tag: []const u8) bool {
    return inListAnyCase(&.{ "select", "option", "optgroup", "datalist", "textarea", "script" }, tag) or std.mem.startsWith(u8, tag, "boink:");
}

/// A part nests no deeper. The page leaves out elements deeper than 512 (`View.render_at`), and a
/// part does not know how deep it is; a template that uses itself gives no parts (gen.zig).
const max_depth = 64;

/// `nodes` as `View.render_page` prints them in a place of namespace `ns` (not `any`).
pub fn print(a: Allocator, o: *std.ArrayList(u8), nodes: []const Node, ns: Ns) E!void {
    for (nodes) |n| switch (n) {
        .text => |t| try escape(a, o, t, false),
        .el => |el| {
            const own = ns.of(el.tag);
            const tag = if (names.isTag(el.tag)) el.tag else names.REFUSED;
            try o.append(a, '<');
            try o.appendSlice(a, tag);
            for (el.attrs) |at| {
                if (!names.isName(at.name) or urls.refusesIn(tag, at.name, at.value)) continue;
                try o.append(a, ' ');
                try o.appendSlice(a, at.name);
                try o.appendSlice(a, "=\"");
                try escape(a, o, at.value, true);
                try o.append(a, '"');
            }
            try o.append(a, '>');
            if (own == .html and inListAnyCase(&voids, el.tag)) continue;
            if (own == .html and isRawText(el.tag)) try raw(a, o, el) else try print(a, o, el.kids, own.kids(el.tag));
            try o.appendSlice(a, "</");
            try o.appendSlice(a, tag);
            try o.append(a, '>');
        },
    };
}

fn escape(a: Allocator, o: *std.ArrayList(u8), t: []const u8, attr: bool) E!void {
    for (t) |c| switch (c) {
        '&' => try o.appendSlice(a, "&amp;"),
        '<' => try o.appendSlice(a, "&lt;"),
        '>' => try o.appendSlice(a, "&gt;"),
        '"' => if (attr) try o.appendSlice(a, "&quot;") else try o.append(a, c),
        else => try o.append(a, c),
    };
}

/// The texts of a raw text element, without one that would end it with the text before it (`View.raw_join`).
fn raw(a: Allocator, o: *std.ArrayList(u8), el: Node.El) E!void {
    const from = o.items.len;
    for (el.kids) |k| {
        const before = o.items.len;
        try o.appendSlice(a, k.text);
        if (endsRaw(el.tag, o.items[from..])) o.shrinkRetainingCapacity(before);
    }
}

fn endsRaw(tag: []const u8, text: []const u8) bool {
    var i: usize = 0;
    while (std.mem.indexOfPos(u8, text, i, "</")) |p| : (i = p + 1) {
        if (ascii.startsWithIgnoreCase(text[p + 2 ..], tag)) return true;
    }
    return ascii.eqlIgnoreCase(tag, "script") and std.mem.indexOf(u8, text, "<!--") != null;
}

/// Whether a part can have `nodes`: nothing that stays, no element in raw text (a crash in Roc), not
/// too deep.
fn fits(nodes: []const Node, depth: usize) bool {
    for (nodes) |n| if (n == .el) {
        const el = n.el;
        if (depth >= max_depth or stays(el.tag)) return false;
        if (isRawText(el.tag)) for (el.kids) |k| if (k == .el) return false;
        if (!fits(el.kids, depth + 1)) return false;
    };
    return true;
}

fn hasText(nodes: []const Node) bool {
    for (nodes) |n| switch (n) {
        .text => return true,
        .el => |el| if (hasText(el.kids)) return true,
    };
    return false;
}

// ---- the parts ----

pub const Part = struct {
    /// The HTML where the page has HTML, and in SVG or MathML when that differs: a void element
    /// has an end tag there, a `<style>` escapes.
    html: []const u8,
    foreign: ?[]const u8 = null,
};

/// The element of a placeholder. In HTML it is void, elsewhere it has an end tag, so the page tells in
/// which namespace it is.
pub const holder = "wbr";

/// The parts of an app: `gen.compile` of each template adds its own.
pub const Parts = struct {
    /// The attribute with the name of the part. No source of the app has the word.
    mark: []const u8 = first_mark,
    /// Not "": there are no parts, for this source prints views itself (`printsViews`).
    why: []const u8 = "",
    /// The program has all of the text (`--whole`): there is no file of parts.
    whole: bool = false,
    map: std.StringArrayHashMapUnmanaged(Part) = .empty,
    /// The template that adds, and how many it has.
    module: []const u8 = "",
    n: u32 = 0,

    /// A new compile of `module`: what an earlier one gave goes.
    pub fn begin(p: *Parts, module: []const u8) void {
        p.module = module;
        p.n = 0;
        var i = p.map.count();
        while (i > 0) {
            i -= 1;
            const k = p.map.keys()[i];
            if (k.len > module.len and k[module.len] == '.' and std.mem.startsWith(u8, k, module)) p.map.swapRemoveAt(i);
        }
    }

    /// The name of a new part with `nodes`, neighbours in a place of namespace `ns`. Null: they
    /// stay in the program.
    pub fn add(p: *Parts, a: Allocator, nodes: []const Node, ns: Ns) E!?[]const u8 {
        if (!fits(nodes, 0)) return null;
        const part: Part = switch (ns) {
            .any => blk: {
                const html = try text(a, nodes, .html);
                const svg = try text(a, nodes, .svg);
                // The rare content that SVG and MathML print in two ways: its elements are tried alone.
                if (!eql(u8, svg, try text(a, nodes, .math))) return null;
                break :blk .{ .html = html, .foreign = if (eql(u8, html, svg)) null else svg };
            },
            else => .{ .html = try text(a, nodes, ns) },
        };
        // An empty element with a short attribute: the placeholder is not smaller, and there is no
        // text that an edit would change.
        if (part.html.len < 64 and !hasText(nodes)) return null;
        const name = try std.fmt.allocPrint(a, "{s}.{d}", .{ p.module, p.n });
        p.n += 1;
        try p.map.put(a, name, part);
        return name;
    }

    fn text(a: Allocator, nodes: []const Node, ns: Ns) E![]const u8 {
        var o: std.ArrayList(u8) = .empty;
        try print(a, &o, nodes, ns);
        return o.items;
    }

    /// The page `body` of the program with the parts in their places. Null: the mark is left in it, a
    /// placeholder that has no part. No source of the app has the word, so it is a fault, of boink or of
    /// a part file of another build, and the page would lack that text.
    pub fn expand(p: *const Parts, a: Allocator, body: []const u8) E!?[]const u8 {
        // No parts: all of the text is in the program, and may have the word.
        if (p.whole) return body;
        const open = try std.fmt.allocPrint(a, "<" ++ holder ++ " {s}=\"", .{p.mark});
        const end = "</" ++ holder ++ ">";
        var o: std.ArrayList(u8) = .empty;
        var at: usize = 0;
        var from: usize = 0;
        while (std.mem.indexOfPos(u8, body, from, open)) |i| {
            from = i + open.len;
            const q = std.mem.indexOfScalarPos(u8, body, from, '"') orelse break;
            const part = p.map.get(body[from..q]) orelse continue;
            if (!std.mem.startsWith(u8, body[q..], "\">")) continue;
            if (p.marked(body[at..i])) return null;
            try o.appendSlice(a, body[at..i]);
            at = q + 2;
            if (std.mem.startsWith(u8, body[at..], end)) {
                at += end.len;
                try o.appendSlice(a, part.foreign orelse part.html);
            } else try o.appendSlice(a, part.html);
            from = at;
        }
        if (p.marked(body[at..])) return null;
        if (at == 0) return body;
        try o.appendSlice(a, body[at..]);
        return o.items;
    }

    fn marked(p: *const Parts, html: []const u8) bool {
        return std.mem.indexOf(u8, html, p.mark) != null;
    }

    /// The file: a line with the mark (and `why`), then for each part a line `NAME BYTES BYTES` (`-`: no
    /// `foreign`) and those bytes. The parts are in the order of their names.
    pub fn write(p: *const Parts, a: Allocator) E![]const u8 {
        const keys = try a.dupe([]const u8, p.map.keys());
        std.mem.sort([]const u8, keys, {}, struct {
            fn less(_: void, x: []const u8, y: []const u8) bool {
                return std.mem.lessThan(u8, x, y);
            }
        }.less);
        var o: std.ArrayList(u8) = .empty;
        try o.print(a, head ++ "{s} {s}\n", .{ p.mark, p.why });
        for (keys) |k| {
            const part = p.map.get(k).?;
            if (part.foreign) |f| try o.print(a, "{s} {d} {d}\n{s}{s}\n", .{ k, part.html.len, f.len, part.html, f }) else try o.print(a, "{s} {d} -\n{s}\n", .{ k, part.html.len, part.html });
        }
        return o.items;
    }

    const head = "boink static html 1 ";

    /// The parts of a file that `write` made. Null: it is not one.
    pub fn read(a: Allocator, file: []const u8) E!?Parts {
        if (!std.mem.startsWith(u8, file, head)) return null;
        var at = std.mem.indexOfScalar(u8, file, '\n') orelse return null;
        const sp = std.mem.indexOfScalarPos(u8, file[0..at], head.len, ' ') orelse return null;
        var p: Parts = .{ .mark = file[head.len..sp], .why = file[sp + 1 .. at] };
        at += 1;
        while (at < file.len) {
            const nl = std.mem.indexOfScalarPos(u8, file, at, '\n') orelse return null;
            var w = std.mem.splitScalar(u8, file[at..nl], ' ');
            const name = w.next() orelse return null;
            const n = std.fmt.parseInt(usize, w.next() orelse return null, 10) catch return null;
            const f = w.next() orelse return null;
            const m: ?usize = if (eql(u8, f, "-")) null else std.fmt.parseInt(usize, f, 10) catch return null;
            const from = nl + 1;
            const end = from +| n +| (m orelse 0);
            if (end >= file.len) return null;
            try p.map.put(a, name, .{ .html = file[from..][0..n], .foreign = if (m) |k| file[from + n ..][0..k] else null });
            at = end + 1;
        }
        return p;
    }
};

const first_mark = "boink-part";

/// A mark that no source of the app has, so no element of the author is a placeholder. The same
/// sources, or others without the word, give the same mark.
pub fn markFor(a: Allocator, app: staticm.App) E![]const u8 {
    var mark: []const u8 = first_mark;
    next: while (true) {
        const taken = std.mem.indexOf(u8, app.app_roc, mark) != null or
            for (app.files) |f| {
                if (std.mem.indexOf(u8, f.src, mark) != null) break true;
            } else for (app.modules) |m| {
                if (std.mem.indexOf(u8, m, mark) != null) break true;
            } else false;
        if (!taken) return mark;
        mark = try std.fmt.allocPrint(a, "{s}-x", .{mark});
        continue :next;
    }
}

/// The first source that prints views itself (`Html.render(..)`, `view.render(m)`): what it prints
/// would have the placeholders as text, where `expand` does not see them. Null: none.
pub fn printsViews(a: Allocator, app: staticm.App) E!?[]const u8 {
    const word = ".render";
    if (std.mem.indexOf(u8, app.app_roc, word) != null) return "app.roc";
    for (app.modules) |m| if (std.mem.indexOf(u8, m, word) != null) return "a .roc file of the app";
    for (app.files) |f| {
        const all = std.mem.count(u8, f.src, word);
        if (all == 0) continue;
        var dd: @import("diag.zig").Diag = .{ .gpa = a, .file = "", .src = f.src };
        var ps: parse.Parser = .{ .src = f.src, .gpa = a, .diag = &dd, .schema = app.schema };
        const file = ps.parseFile() catch |e| switch (e) {
            error.Reported => return f.file,
            else => |x| return x,
        };
        // The word in a text or an attribute is prose, often a sample of code.
        if (all > prose(f.src, file.nodes, word)) return f.file;
    }
    return null;
}

fn prose(src: []const u8, ns: []const parse.Node, word: []const u8) usize {
    var n: usize = 0;
    for (ns) |x| switch (x) {
        .text => |t| n += std.mem.count(u8, t.text(src), word),
        .element => |el| {
            for (el.attrs) |at| if (at.value == .text) {
                n += std.mem.count(u8, at.value.text.text(src), word);
            };
            n += prose(src, el.kids, word);
        },
        .if_ => |b| {
            for (b.arms) |arm| n += prose(src, arm.body, word);
            if (b.else_) |e| n += prose(src, e, word);
        },
        .each => |b| {
            n += prose(src, b.body, word);
            if (b.else_) |e| n += prose(src, e, word);
        },
        .key => |b| n += prose(src, b.body, word),
        .match_ => |b| for (b.cases) |c| {
            n += prose(src, c.body, word);
        },
        .snippet => |b| n += prose(src, b.body, word),
        .render => |b| if (b.fallback) |f| {
            n += prose(src, f, word);
        },
        .await_ => |b| {
            n += prose(src, b.pending, word);
            for ([_]?parse.AwaitPart{ b.then_, b.catch_ }) |part| if (part) |t| {
                n += prose(src, t.body, word);
            };
        },
        .expr, .const_ => {},
    };
    return n;
}

/// A hash of the code of a generated module: its text without the lines that are only a comment, which
/// have the hash of the source and the places in it. Such a line counts, so the lines that roc names in
/// a warning are the same too. With the same hash for each module of the copy (and the same other
/// files), the program is the same and need not be built again (rebuild.zig).
pub fn codeHash(module: []const u8) u64 {
    var h = std.hash.Wyhash.init(0);
    var lines = std.mem.splitScalar(u8, module, '\n');
    // A line of a string that goes over lines starts with `\\`.
    while (lines.next()) |l| {
        if (!std.mem.startsWith(u8, std.mem.trimStart(u8, l, " \t"), "#")) h.update(l);
        h.update("\n");
    }
    return h.final();
}

// ---- tests ----

const testing = std.testing;

fn decoded(a: Allocator, s: []const u8) ![]const u8 {
    return std.Uri.percentDecodeInPlace(try a.dupe(u8, s));
}

/// The rows of a table: lines of words with one space between them.
fn rowsOf(comptime table: []const u8) std.mem.TokenIterator(u8, .scalar) {
    return std.mem.tokenizeScalar(u8, table, '\n');
}

/// A tree of static.txt: `<tag`, `name=value`, `'text` and `/` (the end of the element).
fn treeOf(a: Allocator, words: *std.mem.SplitIterator(u8, .scalar)) ![]const Node {
    var out: std.ArrayList(Node) = .empty;
    while (words.next()) |w| {
        if (eql(u8, w, "/")) break;
        if (w[0] == '\'') {
            try out.append(a, .{ .text = try decoded(a, w[1..]) });
            continue;
        }
        var attrs: std.ArrayList(Attr) = .empty;
        while (words.peek()) |x| {
            if (x[0] == '<' or x[0] == '\'' or x[0] == '/') break;
            _ = words.next();
            const eq = std.mem.indexOfScalar(u8, x, '=').?;
            try attrs.append(a, .{ .name = try decoded(a, x[0..eq]), .value = try decoded(a, x[eq + 1 ..]) });
        }
        try out.append(a, .{ .el = .{ .tag = try decoded(a, w[1..]), .attrs = attrs.items, .kids = try treeOf(a, words) } });
    }
    return out.items;
}

test "the printer: static.txt, which View.render_page is held to" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var rows = rowsOf(@embedFile("static_table"));
    var n: usize = 0;
    while (rows.next()) |row| {
        if (row[0] == '#') continue;
        const tab = std.mem.indexOfScalar(u8, row, '\t').?;
        var words = std.mem.splitScalar(u8, row[0..tab], ' ');
        const tree = try treeOf(a, &words);
        var o: std.ArrayList(u8) = .empty;
        try print(a, &o, tree, .html);
        errdefer std.debug.print("row: {s}\n", .{row});
        try testing.expectEqualStrings(try decoded(a, row[tab + 1 ..]), o.items);
        n += 1;
    }
    try testing.expect(n >= 25);
}

test "the printer: markup.txt, names.txt and urls.txt" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var rows = rowsOf(@embedFile("markup_table"));
    var n: usize = 0;
    while (rows.next()) |row| if (row[0] != '#') {
        errdefer std.debug.print("row: {s}\n", .{row});
        var f = std.mem.splitScalar(u8, row, ' ');
        const place = f.next().?;
        const el: Node = .{ .el = .{ .tag = try decoded(a, f.next().?), .kids = try a.dupe(Node, &.{.{ .text = try decoded(a, f.next().?) }}) } };
        const ns: Ns = if (eql(u8, place, "svg")) .svg else if (eql(u8, place, "math")) .math else if (eql(u8, place, "fo")) Ns.svg.kids("foreignObject") else if (eql(u8, place, "mtext")) Ns.math.kids("mtext") else .html;
        var o: std.ArrayList(u8) = .empty;
        try print(a, &o, &.{el}, ns);
        try testing.expectEqualStrings(try decoded(a, f.next().?), o.items);
        n += 1;
    };
    rows = rowsOf(@embedFile("names_table"));
    while (rows.next()) |row| if (row[0] != '#') {
        errdefer std.debug.print("row: {s}\n", .{row});
        var f = std.mem.splitScalar(u8, row, ' ');
        const kept = !eql(u8, f.next().?, "refuse");
        const tag = eql(u8, f.next().?, "tag");
        const name = try decoded(a, f.next() orelse "");
        const el: Node.El = if (tag) .{ .tag = name } else .{ .tag = "i", .attrs = &.{.{ .name = name, .value = "v" }} };
        const want = if (tag)
            try std.fmt.allocPrint(a, "<{0s}></{0s}>", .{if (kept) name else "boink-refused"})
        else if (kept) try std.fmt.allocPrint(a, "<i {s}=\"v\"></i>", .{name}) else "<i></i>";
        var o: std.ArrayList(u8) = .empty;
        // Not HTML, where the tag can be a void element.
        try print(a, &o, &.{.{ .el = el }}, .svg);
        // A handler's name is one, and the page refuses it.
        if (tag or !urls.isHandler(name)) try testing.expectEqualStrings(want, o.items);
        n += 1;
    };
    rows = rowsOf(urls.table);
    while (rows.next()) |row| if (row[0] != '#') {
        errdefer std.debug.print("row: {s}\n", .{row});
        var f = std.mem.splitScalar(u8, row, ' ');
        const want = f.next().?;
        const tag = if (std.mem.endsWith(u8, want, "-in")) f.next().? else "i";
        const el: Node = .{ .el = .{ .tag = tag, .attrs = try a.dupe(Attr, &.{.{ .name = f.next().?, .value = try decoded(a, f.next() orelse "") }}) } };
        var o: std.ArrayList(u8) = .empty;
        try print(a, &o, &.{el}, .svg);
        try testing.expectEqual(!std.mem.startsWith(u8, want, "refuse"), std.mem.indexOfScalar(u8, o.items, '=') != null);
        n += 1;
    };
    try testing.expect(n > 200);
}

test "parts: names, namespaces, what stays; the file; expand" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var p: Parts = .{};
    p.begin("Intro");
    const x: Node = .{ .text = "a\n<b" };
    const br: Node = .{ .el = .{ .tag = "br" } };
    try testing.expectEqualStrings("Intro.0", (try p.add(a, &.{.{ .el = .{ .tag = "p", .kids = &.{ x, br } } }}, .any)).?);
    try testing.expectEqualStrings("Intro.1", (try p.add(a, &.{ x, .{ .el = .{ .tag = "b", .kids = &.{x} } } }, .any)).?);
    try testing.expectEqualStrings("Intro.2", (try p.add(a, &.{.{ .el = .{ .tag = "g", .kids = &.{ x, br } } }}, .svg)).?);
    // No text and short; a field; a script; an element in a style; SVG and MathML differ; too deep.
    try testing.expectEqual(null, try p.add(a, &.{br}, .any));
    for ([_][]const u8{ "option", "Script", "boink:head" }) |tag|
        try testing.expectEqual(null, try p.add(a, &.{.{ .el = .{ .tag = "p", .kids = &.{.{ .el = .{ .tag = tag, .kids = &.{x} } }} } }}, .html));
    try testing.expectEqual(null, try p.add(a, &.{.{ .el = .{ .tag = "style", .kids = &.{br} } }}, .html));
    const desc: Node = .{ .el = .{ .tag = "desc", .kids = &.{ x, br } } };
    try testing.expectEqual(null, try p.add(a, &.{desc}, .any));
    try testing.expectEqualStrings("Intro.3", (try p.add(a, &.{desc}, .svg)).?);
    var deep: Node = x;
    for (0..max_depth + 1) |_| {
        const kids = try a.dupe(Node, &.{deep});
        deep = .{ .el = .{ .tag = "b", .kids = kids } };
    }
    try testing.expectEqual(null, try p.add(a, &.{deep}, .html));
    try testing.expect(try p.add(a, deep.el.kids, .html) != null);

    const file = try p.write(a);
    const q = (try Parts.read(a, file)).?;
    try testing.expectEqualStrings(file, try q.write(a));
    try testing.expectEqual(5, q.map.count());
    for ([_][]const u8{ "", "x", file[0 .. file.len - 2] }) |bad| try testing.expectEqual(null, try Parts.read(a, bad));

    try testing.expectEqualStrings(
        "<i>1</i><p>a\n&lt;b<br></p>-<p>a\n&lt;b<br></br></p>-a\n&lt;b<b>a\n&lt;b</b>-",
        (try q.expand(a, "<i>1</i><wbr boink-part=\"Intro.0\">-<wbr boink-part=\"Intro.0\"></wbr>-<wbr boink-part=\"Intro.1\">-")).?,
    );
    // The mark is left: as text, an unknown name, another attribute; before a part and after it.
    for ([_][]const u8{ "&lt;wbr boink-part=\"Intro.0\"&gt;", "<wbr boink-part=\"Intro.9\">", "<wbr boink-part=\"Intro.0\" id=\"k\">" }) |left| {
        try testing.expectEqual(null, try q.expand(a, left));
        try testing.expectEqual(null, try q.expand(a, try std.mem.concat(a, u8, &.{ left, "<wbr boink-part=\"Intro.0\">" })));
        try testing.expectEqual(null, try q.expand(a, try std.mem.concat(a, u8, &.{ "<wbr boink-part=\"Intro.0\">", left })));
        try testing.expectEqualStrings(left, (try (Parts{ .whole = true }).expand(a, left)).?);
    }
    // Not once more in what came in.
    try testing.expectEqualStrings("<g>a\n&lt;b<br></br></g>", (try q.expand(a, "<wbr boink-part=\"Intro.2\"></wbr>")).?);

    // A second compile of the template, and of no other.
    p.begin("Int");
    try testing.expectEqual(5, p.map.count());
    p.begin("Intro");
    try testing.expectEqual(0, p.map.count());
}

test "the mark is in no source; an app that prints views" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\<script lang="roc">
        \\Binds : {}
        \\</script>
        \\<p title="x.render(y)">Html.render(view, m) {1.to_str()}</p>
    ;
    var app: staticm.App = .{ .files = &.{.{ .file = "A.boink", .module = "A", .src = src }}, .app_roc = "view = A.view" };
    try testing.expectEqualStrings("boink-part", try markFor(a, app));
    try testing.expectEqual(null, try printsViews(a, app));
    app.modules = &.{"x = \"<wbr boink-part=\\\"A.0\\\">\""};
    try testing.expectEqualStrings("boink-part-x", try markFor(a, app));
    app.modules = &.{"x = Html.render(A.view, {})"};
    try testing.expectEqualStrings("a .roc file of the app", (try printsViews(a, app)).?);
    app.modules = &.{};
    const uses = [_]staticm.Source{.{ .file = "B.boink", .module = "B", .src = try std.mem.replaceOwned(u8, a, src, "1.to_str()", "Html.render(A.view, 1)") }};
    app.files = &uses;
    try testing.expectEqualStrings("B.boink", (try printsViews(a, app)).?);
}

test "codeHash: comments are no code" {
    const m = "## a\nx = \"# b\"\n\t# c\ny =\n\t\\\\# d\n";
    try testing.expectEqual(codeHash(m), codeHash("## z\nx = \"# b\"\n\t# zz\ny =\n\t\\\\# d\n"));
    // A line more moves the lines of a warning.
    try testing.expect(codeHash(m) != codeHash("## a\n## b\nx = \"# b\"\n\t# c\ny =\n\t\\\\# d\n"));
    try testing.expect(codeHash(m) != codeHash("## a\nx = \"# z\"\n\t# c\ny =\n\t\\\\# d\n"));
    try testing.expect(codeHash(m) != codeHash("## a\nx = \"# b\"\n\t# c\ny =\n\t\\\\# z\n"));
}
