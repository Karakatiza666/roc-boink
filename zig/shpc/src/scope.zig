//! The names a template binds that are in scope at a point (docs/SHPC_DESIGN.md 4.4):
//! `{#each}` items and indexes, `selected` in the body of an `{#each ... select=}`,
//! `{@const}` names later in their block, `{#key e as k}` names, and snippet
//! parameters (a snippet body sees only those, 4.6). Model fields, props, `model`,
//! `event` and `ctx` are not template names: the caller adds them.
//!
//! One implementation of these rules for the language server (`lsp_analyze.zig`) and
//! shpc: with `Options.explain`, the generator checks that this gives, at every hole
//! and handler, the template names its own scope has (`Gen.checkScope`).
//!
//! `componentsUsed`: the components a template uses (an element whose tag starts with
//! a capital letter is the sibling `Tag.shp`), so a server can re-check a component's
//! users after an edit of it. The generator checks it against the components it lowered.

const std = @import("std");
const parse = @import("parse.zig");
const Allocator = std.mem.Allocator;

pub const Kind = enum { item, index, selected, constant, key, param };

pub const Binding = struct {
    name: []const u8,
    kind: Kind,
    /// Where the name is bound (its offset in the source).
    at: u32,
    /// The source of its value: a `{@const}` or `{#key}` expression, "" otherwise.
    detail: []const u8 = "",
    /// For an item, index or `selected`: its `{#each}` (the language server types the
    /// item from the source path).
    each: ?*const parse.Each = null,
};

pub const At = struct {
    /// Outermost first; a later binding of a name shadows an earlier one.
    names: []const Binding,
    /// In a snippet body: only its parameters are template names here (4.6).
    in_snippet: bool,
    /// In the body of an `{#each ... select=}`.
    in_select: bool,
};

/// The template names in scope at byte `off` of `src`, whose parse is `nodes`.
pub fn scopeAt(a: Allocator, src: []const u8, nodes: []const parse.Node, off: u32) Allocator.Error!At {
    var w: Walk = .{ .a = a, .src = src, .off = off };
    try w.walk(nodes, @intCast(src.len));
    return .{ .names = w.names.items, .in_snippet = w.in_snippet, .in_select = w.in_select };
}

/// The binding of `name` at `at`, or null (the innermost, as in Roc).
pub fn find(at: At, name: []const u8) ?Binding {
    var k = at.names.len;
    while (k > 0) {
        k -= 1;
        if (std.mem.eql(u8, at.names[k].name, name)) return at.names[k];
    }
    return null;
}

const Walk = struct {
    a: Allocator,
    src: []const u8,
    off: u32,
    names: std.ArrayList(Binding) = .empty,
    in_snippet: bool = false,
    in_select: bool = false,

    fn push(w: *Walk, b: Binding) !void {
        try w.names.append(w.a, b);
    }

    /// The node of `nodes` that holds the point; `{@const}`s before it bind.
    fn walk(w: *Walk, nodes: []const parse.Node, end: u32) Allocator.Error!void {
        for (nodes, 0..) |*n, i| {
            const start = nodeStart(n.*);
            const e: u32 = if (i + 1 < nodes.len) nodeStart(nodes[i + 1]) else end;
            if (w.off < start) return;
            if (n.* == .const_) {
                // Later in its block (4.4).
                const c = n.const_;
                if (w.off > c.e.span.end) try w.push(.{ .name = c.name.text(w.src), .kind = .constant, .at = c.name.start, .detail = c.e.span.text(w.src) });
                continue;
            }
            if (w.off >= e and i + 1 < nodes.len) continue;
            try w.descend(n, e);
            return;
        }
    }

    fn descend(w: *Walk, n: *const parse.Node, end: u32) Allocator.Error!void {
        const off = w.off;
        switch (n.*) {
            .element => |el| try w.walk(el.kids, end),
            .if_ => |x| {
                var pick: ?[]const parse.Node = null;
                for (x.arms) |arm| if (arm.body.len > 0 and nodeStart(arm.body[0]) <= off) {
                    pick = arm.body;
                };
                if (x.else_) |els| if (els.len > 0 and nodeStart(els[0]) <= off) {
                    pick = els;
                };
                if (pick) |p| try w.walk(p, end);
            },
            .each => |*x| {
                if (off <= x.tag_end) {
                    // In the block tag: the key and `select=` see the item.
                    if (off > x.item.end) try w.pushItem(x);
                    return;
                }
                if (x.else_) |els| if (els.len > 0 and nodeStart(els[0]) <= off) {
                    try w.walk(els, end);
                    return;
                };
                try w.pushItem(x);
                if (x.select) |sel| {
                    w.in_select = true;
                    try w.push(.{ .name = "selected", .kind = .selected, .at = sel.span.start, .each = x });
                }
                try w.walk(x.body, end);
            },
            .key => |x| {
                if (x.as_) |as_| if (off > x.e.span.end) try w.push(.{ .name = as_.text(w.src), .kind = .key, .at = as_.start, .detail = x.e.span.text(w.src) });
                try w.walk(x.body, end);
            },
            .snippet => |x| {
                w.names.clearRetainingCapacity();
                w.in_snippet = true;
                w.in_select = false;
                for (x.params) |p| try w.push(.{ .name = p.text(w.src), .kind = .param, .at = p.start, .detail = "snippet parameter" });
                try w.walk(x.body, end);
            },
            else => {},
        }
    }

    fn pushItem(w: *Walk, x: *const parse.Each) !void {
        try w.push(.{ .name = x.item.text(w.src), .kind = .item, .at = x.item.start, .each = x });
        if (x.index) |ix| try w.push(.{ .name = ix.text(w.src), .kind = .index, .at = ix.start, .each = x });
    }
};

/// A component element of a template: its tag (the module, `Counter` for
/// `Counter.shp` beside the template) and where the tag is.
pub const Use = struct { name: []const u8, at: u32 };

/// Every component element of `nodes`, in source order, also in blocks and snippets.
pub fn componentsUsed(a: Allocator, src: []const u8, nodes: []const parse.Node) Allocator.Error![]const Use {
    var out: std.ArrayList(Use) = .empty;
    try usesIn(a, src, nodes, &out);
    return out.items;
}

/// The tag rule of the generator (`Gen.isComponentTag`).
pub fn isComponentTag(tag: []const u8) bool {
    return tag.len > 0 and std.ascii.isUpper(tag[0]);
}

fn usesIn(a: Allocator, src: []const u8, nodes: []const parse.Node, out: *std.ArrayList(Use)) Allocator.Error!void {
    for (nodes) |n| switch (n) {
        .element => |el| {
            const tag = el.tag.text(src);
            if (isComponentTag(tag)) try out.append(a, .{ .name = tag, .at = el.tag.start });
            try usesIn(a, src, el.kids, out);
        },
        .if_ => |x| {
            for (x.arms) |arm| try usesIn(a, src, arm.body, out);
            if (x.else_) |e| try usesIn(a, src, e, out);
        },
        .each => |x| {
            try usesIn(a, src, x.body, out);
            if (x.else_) |e| try usesIn(a, src, e, out);
        },
        .key => |x| try usesIn(a, src, x.body, out),
        .snippet => |x| try usesIn(a, src, x.body, out),
        else => {},
    };
}

pub fn nodeStart(n: parse.Node) u32 {
    return switch (n) {
        .element => |e| e.open,
        .text => |t| t.start,
        .expr => |e| e.span.start,
        .if_ => |x| x.open,
        .each => |x| x.open,
        .key => |x| x.open,
        .const_ => |x| x.open,
        .snippet => |x| x.open,
        .render => |x| x.open,
    };
}

test "scopeAt: an item and index in the body and the key, a const after itself, a key name, snippet parameters only" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const diagm = @import("diag.zig");
    const src =
        \\<script lang="roc">
        \\Model : { xs : List({ id : U64 }), k : U64 }
        \\</script>
        \\<ul>{#each xs as x, i (x.id)}{@const two = i * 2}<li>{two}</li>{/each}{#key k as kk}<b>{kk}</b>{/key}</ul>
        \\{#snippet row(r)}<p>{r}</p>{/snippet}
    ;
    var d: diagm.Diag = .{ .gpa = a, .file = "T.shp", .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d };
    const file = try ps.parseFile();
    const at = struct {
        fn names(al: Allocator, s: []const u8, f: parse.File, needle: []const u8, delta: u32) ![]const u8 {
            const off: u32 = @intCast(std.mem.indexOf(u8, s, needle).? + delta);
            const r = try scopeAt(al, s, f.nodes, off);
            var out: std.ArrayList(u8) = .empty;
            for (r.names) |b| {
                if (out.items.len > 0) try out.append(al, ' ');
                try out.appendSlice(al, b.name);
            }
            return out.items;
        }
    };
    try std.testing.expectEqualStrings("x i", try at.names(a, src, file, "x.id)", 0));
    try std.testing.expectEqualStrings("x i", try at.names(a, src, file, "i * 2", 0));
    try std.testing.expectEqualStrings("x i two", try at.names(a, src, file, "{two}", 1));
    try std.testing.expectEqualStrings("kk", try at.names(a, src, file, "{kk}", 1));
    try std.testing.expectEqualStrings("r", try at.names(a, src, file, "{r}", 1));
    try std.testing.expectEqualStrings("", try at.names(a, src, file, "<ul>", 0));
}

test "componentsUsed: component tags in elements, blocks and snippets, in order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const diagm = @import("diag.zig");
    const src =
        \\<script lang="roc">
        \\Model : { xs : List(U64), on : Bool }
        \\</script>
        \\<main><Counter state={on} />{#if on}<Panel />{/if}{#each xs as x (x)}<Row />{/each}<b>{@render s()}</b></main>
        \\{#snippet s()}<Counter />{/snippet}
    ;
    var d: diagm.Diag = .{ .gpa = a, .file = "T.shp", .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d };
    const file = try ps.parseFile();
    const uses = try componentsUsed(a, src, file.nodes);
    try std.testing.expectEqual(@as(usize, 4), uses.len);
    try std.testing.expectEqualStrings("Counter", uses[0].name);
    try std.testing.expectEqualStrings("Panel", uses[1].name);
    try std.testing.expectEqualStrings("Row", uses[2].name);
    try std.testing.expectEqualStrings("Counter", uses[3].name);
    try std.testing.expectEqual(@as(u32, @intCast(std.mem.indexOf(u8, src, "Counter state").?)), uses[0].at);
}
