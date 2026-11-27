//! The names a template binds that are in scope at a point (docs/TEMPLATES_DESIGN.md 4.4):
//! `{#each}` items and indexes, `selected` in the body of an `{#each ... select=}`,
//! `{@const}` names later in their block, `{#key e as k}` names, and snippet
//! parameters (a snippet body sees only those, 4.6). Model fields, props, `model`,
//! `event` and `ctx` are not template names: the caller adds them.
//!
//! One implementation of these rules for the language server (`lsp_analyze.zig`) and
//! boink: with `Options.explain`, the generator checks that this gives, at every hole
//! and handler, the template names its own scope has (`Gen.checkScope`).
//!
//! `componentsUsed`: the components a template uses (an element whose tag starts with
//! a capital letter is the sibling `Tag.boink`), so a server can re-check a component's
//! users after an edit of it. The generator checks it against the components it lowered.
//!
//! `checkUses`: each component use checked against the `Props` of its component
//! (`componentProps` of the sibling `Tag.boink`): a prop the use does not give is an error,
//! an attribute that is not a prop a warning. `boink` runs it for every template it
//! compiles from a file (main.zig); the language server as you type.

const std = @import("std");
const parse = @import("parse.zig");
const gen = @import("gen.zig");
const schemam = @import("schema.zig");
const Allocator = std.mem.Allocator;

pub const Kind = enum { item, index, selected, constant, key, param, value };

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
            .await_ => |*x| {
                // In the block tag: the task and the key see no part value.
                if (off <= x.tag_end) return;
                var pick: ?parse.AwaitPart = null;
                for ([_]?parse.AwaitPart{ x.then_, x.catch_ }) |op| if (op) |pt| if (pt.at <= off) {
                    pick = pt;
                };
                const pt = pick orelse return w.walk(x.pending, end);
                if (pt.name) |nm| if (!std.mem.eql(u8, nm.text(w.src), "_") and off > nm.end)
                    try w.push(.{ .name = nm.text(w.src), .kind = .value, .at = nm.start, .detail = if (x.then_ != null and x.then_.?.at == pt.at) "the value of the task (`{:then}`)" else "the error of the task (`{:catch}`)" });
                try w.walk(pt.body, end);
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
/// `Counter.boink` beside the template), where the tag is, and the element.
pub const Use = struct { name: []const u8, at: u32, el: *const parse.Element };

/// Every component element of `nodes`, in source order, also in blocks and snippets.
pub fn componentsUsed(a: Allocator, src: []const u8, nodes: []const parse.Node) Allocator.Error![]const Use {
    var out: std.ArrayList(Use) = .empty;
    try usesIn(a, src, nodes, &out);
    return out.items;
}

/// A component a template may use: its name (`Counter` for `Counter.boink`) and its
/// `Props` (`componentProps` of its text).
pub const Component = struct { name: []const u8, props: []const parse.Field };

/// A finding of `checkUses` about one component use.
pub const UseDiag = struct {
    use: Use,
    /// `err`: a prop the component declares and the use does not give (the component
    /// reads it). `warning`: an attribute the component does not declare (roc's records
    /// are open, so roc does not object).
    severity: enum { err, warning },
    /// The source range it is about: the attribute's name, or the tag for a missing prop.
    start: u32,
    end: u32,
    /// The prop.
    prop: []const u8,
    /// "COMPONENT PROP".
    title: []const u8 = "COMPONENT PROP",
    /// One sentence, as boink prints it.
    message: []const u8,
};

/// Each component use of `nodes` checked against the `Props` of its component: a use of
/// a name not in `comps` is not checked (not a template component, or its `Props` is
/// not known). `state` is the place, not a prop; handlers, `bind:`, `class:` and `style:`
/// on a use have their own messages in the generator.
pub fn checkUses(a: Allocator, sc: *const schemam.Schema, src: []const u8, nodes: []const parse.Node, comps: []const Component) Allocator.Error![]const UseDiag {
    var out: std.ArrayList(UseDiag) = .empty;
    for (try componentsUsed(a, src, nodes)) |u| {
        const c = for (comps) |c| {
            if (std.mem.eql(u8, c.name, u.name)) break c;
        } else continue;
        const el = u.el;
        var list: std.ArrayList(u8) = .empty;
        for (c.props, 0..) |p, k| try list.print(a, "{s}`{s}`", .{ if (k == 0) "" else ", ", p.name });
        const declared = if (c.props.len == 0) try std.fmt.allocPrint(a, "`{s}` has no props", .{c.name}) else try std.fmt.allocPrint(a, "the props of `{s}` are {s}", .{ c.name, list.items });
        for (el.attrs) |at| {
            if (gen.kindOf(sc, at) != .plain) continue;
            const name = at.name.text(src);
            if (std.mem.eql(u8, name, "state")) continue;
            for (c.props) |p| {
                if (std.mem.eql(u8, p.name, name)) break;
            } else try out.append(a, .{
                .use = u,
                .severity = .warning,
                .start = at.name.start,
                .end = at.name.end,
                .prop = name,
                .message = try std.fmt.allocPrint(a, "`{s}` is not a prop of `{s}` ({s}.boink): {s}.", .{ name, c.name, c.name, declared }),
            });
        }
        for (c.props) |p| {
            for (el.attrs) |at| {
                if (gen.kindOf(sc, at) == .plain and std.mem.eql(u8, at.name.text(src), p.name)) break;
            } else try out.append(a, .{
                .use = u,
                .severity = .err,
                .start = el.tag.start,
                .end = el.tag.end,
                .prop = p.name,
                .message = try std.fmt.allocPrint(a, "`{s}` takes the prop `{s} : {s}` ({s}.boink), and this use does not give it.", .{ c.name, p.name, p.ty, c.name }),
            });
        }
    }
    return out.items;
}

/// The `Props` of a component template (the text of `Tag.boink`): its fields, none when it
/// declares no `Props`; null when the text is not a component (no `component` script), or
/// does not parse, or `Props` is not a record.
pub fn componentProps(a: Allocator, src: []const u8) Allocator.Error!?[]const parse.Field {
    const diagm = @import("diag.zig");
    var d: diagm.Diag = .{ .gpa = a, .file = "", .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d };
    const file = ps.parseFile() catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Reported => return null,
    };
    for (file.scripts) |s| {
        if (s.module or !s.component) continue;
        const info = try parse.scanScript(a, src, s.body);
        for (info.aliases) |al| if (std.mem.eql(u8, al.name, "Props")) return try parse.recordFields(a, al.body);
        return &.{};
    }
    return null;
}

/// The tag rule of the generator (`Gen.isComponentTag`).
pub fn isComponentTag(tag: []const u8) bool {
    return tag.len > 0 and std.ascii.isUpper(tag[0]);
}

fn usesIn(a: Allocator, src: []const u8, nodes: []const parse.Node, out: *std.ArrayList(Use)) Allocator.Error!void {
    for (nodes) |*n| switch (n.*) {
        .element => |*el| {
            const tag = el.tag.text(src);
            if (isComponentTag(tag)) try out.append(a, .{ .name = tag, .at = el.tag.start, .el = el });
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
        .await_ => |x| {
            try usesIn(a, src, x.pending, out);
            if (x.then_) |pt| try usesIn(a, src, pt.body, out);
            if (x.catch_) |pt| try usesIn(a, src, pt.body, out);
        },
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
        .await_ => |x| x.open,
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
    var d: diagm.Diag = .{ .gpa = a, .file = "T.boink", .src = src };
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
    var d: diagm.Diag = .{ .gpa = a, .file = "T.boink", .src = src };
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

test "checkUses: a missing prop is an error at the tag, an unknown one a warning at its name; state is not a prop" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const diagm = @import("diag.zig");
    const counter =
        \\<script lang="roc" component>
        \\Model : { count : I64 }
        \\
        \\Props : { label : Str, step : I64 }
        \\</script>
        \\<b>{label}: {count}</b>
    ;
    const props = (try componentProps(a, counter)).?;
    try std.testing.expectEqual(@as(usize, 2), props.len);
    try std.testing.expectEqualStrings("step", props[1].name);
    try std.testing.expectEqualStrings("I64", props[1].ty);
    // Not a component: no props to check against.
    try std.testing.expect(try componentProps(a, "<script lang=\"roc\">\nModel : { n : I64 }\n</script>\n<p>{n}</p>\n") == null);
    const src =
        \\<script lang="roc">
        \\Model : { n : I64, xs : List(I64) }
        \\</script>
        \\<main><Counter state={n} label="a" step={1} />{#each xs as x (x)}<Counter state={x} label="b" colour="red" />{/each}<Other zap={1} /></main>
    ;
    var d: diagm.Diag = .{ .gpa = a, .file = "T.boink", .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d };
    const file = try ps.parseFile();
    const uses = try componentsUsed(a, src, file.nodes);
    try std.testing.expectEqual(@as(usize, 3), uses.len);
    try std.testing.expectEqualStrings("Counter", uses[1].el.tag.text(src));
    try std.testing.expectEqual(uses[1].at, uses[1].el.tag.start);
    const ds = try checkUses(a, &schemam.html, src, file.nodes, &.{.{ .name = "Counter", .props = props }});
    try std.testing.expectEqual(@as(usize, 2), ds.len);
    try std.testing.expect(ds[0].severity == .warning);
    try std.testing.expectEqualStrings("colour", ds[0].prop);
    try std.testing.expectEqualStrings("colour", src[ds[0].start..ds[0].end]);
    try std.testing.expectEqualStrings("`colour` is not a prop of `Counter` (Counter.boink): the props of `Counter` are `label`, `step`.", ds[0].message);
    try std.testing.expect(ds[1].severity == .err);
    try std.testing.expectEqualStrings("step", ds[1].prop);
    try std.testing.expectEqual(uses[1].at, ds[1].start);
    try std.testing.expectEqualStrings("`Counter` takes the prop `step : I64` (Counter.boink), and this use does not give it.", ds[1].message);
}
