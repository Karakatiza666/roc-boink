//! The names a template binds that are in scope at a point (docs/TEMPLATES_DESIGN.md 4.4):
//! `{#each}` items and indexes, `selected` in the body of an `{#each ... select=}`,
//! `{@const}` names later in their block, `{#key e as k}` names, and snippet
//! parameters (a snippet body sees only those, 4.6). Model fields, props, `model`,
//! A handler's parameters (the event's and the `Ctx`'s) are not template names: the caller adds them.
//!
//! One implementation of these rules for the language server (`lsp_analyze.zig`) and
//! boink: with `Options.explain`, the generator checks that this gives, at every hole
//! and handler, the template names its own scope has (`Gen.checkScope`).
//!
//! `componentsUsed`: the components a template uses (an element whose tag starts with
//! a capital letter is the sibling `Tag.boink`), so a server can re-check a component's
//! users after an edit of it. The generator checks it against the components it lowered.
//!
//! `checkUses`: each component use checked against the `Props` and `Binds` of its component
//! (`componentDecl` of the sibling `Tag.boink`): a prop or a bind the use does not give is an
//! error, as is a value for a bindable prop or a `bind:` of a name that is not one; an
//! attribute that is not a prop a warning. `boink` runs it for every template it
//! compiles from a file (main.zig); the language server as you type.
//!
//! `componentSlots` and `checkSlots` (JF7): the slots of a component (its `{@render name()}`
//! and `{#render name()}{:else}...{/render}` that are not snippets of its own) and each use checked against
//! them: content or a snippet for a slot it does not have, a slot given twice, a snippet with
//! another number of arguments, and content of more than one root for a slot that is the root
//! of a block are errors.
//!
//! `checkFocus` (KT4): a `ctx.focus!("#id")` whose literal id no element of the template
//! (its blocks, snippets and components) has is an error; boink and the server run it
//! with `checkUses`.

const std = @import("std");
const parse = @import("parse.zig");
const gen = @import("gen.zig");
const schemam = @import("schema.zig");
const lex = @import("lex.zig");
const importsm = @import("imports.zig");
const Allocator = std.mem.Allocator;

pub const Kind = enum { item, index, selected, constant, key, param, value, payload, pattern };

pub const Binding = struct {
    name: []const u8,
    kind: Kind,
    /// Where the name is bound (its offset in the source).
    at: u32,
    /// The source of its value: a `{@const}` or `{#key}` expression, the pattern of a
    /// `{:case}` for a payload, "" otherwise.
    detail: []const u8 = "",
    /// For an item, index or `selected`: its `{#each}` (the language server types the
    /// item from the source path).
    each: ?*const parse.Each = null,
    /// For a payload: its `{#match}`, and the tag and argument index when the name is a
    /// whole argument of the top-level tag (`Loaded(t, n)`); the language server types it.
    match: ?*const parse.Match = null,
    tag: []const u8 = "",
    /// For a payload, its argument of the tag; for a parameter, its position.
    arg: u32 = 0,
    /// For a parameter: the name of its snippet, and for the content of a slot (a snippet
    /// at a component use, JF7) the tag of the use; the language server reads the slot's
    /// argument in the component.
    snippet: []const u8 = "",
    comp: []const u8 = "",
    /// For a parameter of a snippet of the template: its declared Roc type (P3a), "" when it has none.
    ty: []const u8 = "",
};

pub const At = struct {
    /// Outermost first; a later binding of a name shadows an earlier one.
    names: []const Binding,
    /// In a snippet body: only its parameters are template names here (4.6).
    in_snippet: bool,
    /// In the body of an `{#each ... select=}`.
    in_select: bool,
};

/// The tag and argument index of the name at `start` when the pattern is `Tag(.., name, ..)`
/// (or `Tag(..) as x`) with the name as a whole argument; else tag "".
fn directArg(src: []const u8, toks: []const lex.Tok, start: u32) struct { tag: []const u8 = "", arg: u32 = 0 } {
    if (toks.len < 3 or toks[0].kind != .upper or toks[1].kind != .lparen) return .{};
    // The pattern may end in `as name`.
    const close = lex.matching(toks, 1) orelse return .{};
    const as_name = close + 3 == toks.len and std.mem.eql(u8, src[toks[close + 1].start..toks[close + 1].end], "as");
    if (close + 1 != toks.len and !as_name) return .{};
    var d: usize = 0;
    var arg: u32 = 0;
    for (toks[2..close], 2..) |t, k| switch (t.kind) {
        .lparen, .lbrack, .lbrace => d += 1,
        .rparen, .rbrack, .rbrace => d -|= 1,
        .comma => if (d == 0) {
            arg += 1;
        },
        else => if (d == 0 and t.start == start) {
            const before = toks[k - 1].kind;
            const after = toks[k + 1].kind;
            if ((before == .lparen or before == .comma) and (after == .rparen or after == .comma))
                return .{ .tag = src[toks[0].start..toks[0].end], .arg = arg };
            return .{};
        },
    };
    return .{};
}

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
            // LD5: `{@load row = member(id)}` names the state, later in its block (LOAD_DESIGN 2.6).
            if (n.* == .element) if (n.element.load) |l| {
                const t = l.e.toks;
                if (t.len > 2 and t[0].kind == .lower and t[1].kind == .eq and w.off > l.e.span.end)
                    try w.push(.{ .name = w.src[t[0].start..t[0].end], .kind = .constant, .at = t[0].start, .detail = w.src[t[2].start..l.e.span.end] });
                continue;
            };
            if (w.off >= e and i + 1 < nodes.len) continue;
            try w.descend(n, e);
            return;
        }
    }

    fn descend(w: *Walk, n: *const parse.Node, end: u32) Allocator.Error!void {
        const off = w.off;
        switch (n.*) {
            .element => |el| {
                // A snippet at a component use is the content of a slot (JF7): it sees the
                // names around the use and its parameters, the slot's arguments.
                if (isComponentTag(el.tag.text(w.src))) for (el.kids, 0..) |*k, i| {
                    if (k.* != .snippet or off < k.snippet.open) continue;
                    const e: u32 = if (i + 1 < el.kids.len) nodeStart(el.kids[i + 1]) else end;
                    if (off >= e and i + 1 < el.kids.len) continue;
                    const x = k.snippet;
                    for (x.params, 0..) |p, pi| try w.push(.{ .name = p.text(w.src), .kind = .param, .at = p.start, .detail = "slot argument", .arg = @intCast(pi), .snippet = x.name.text(w.src), .comp = el.tag.text(w.src) });
                    return w.walk(x.body, e);
                };
                try w.walk(el.kids, end);
            },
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
                    // In the block tag: the key and `select=` see the item; the range handler of a
                    // lazy each (`onrange=`, WN2) stands at the each, outside its item.
                    const in_range = if (x.onrange) |oa| off >= oa.name.start and off <= oa.value.expr.span.end + 1 else false;
                    if (off > x.item.end and !in_range) try w.pushItem(x);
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
            .match_ => |*x| {
                // A case's names are in its guard and its body (JF5); `e` sees none.
                var pick: ?parse.Case = null;
                for (x.cases) |cs| if (cs.at <= off) {
                    pick = cs;
                };
                const cs = pick orelse return;
                if (off > cs.pat.span.end) for (try lex.patternBinders(w.a, w.src, cs.pat.toks)) |u| {
                    const d = directArg(w.src, cs.pat.toks, u.start);
                    try w.push(.{ .name = u.name, .kind = .payload, .at = u.start, .detail = cs.pat.span.text(w.src), .match = x, .tag = d.tag, .arg = d.arg });
                };
                try w.walk(cs.body, end);
            },
            .snippet => |x| {
                w.names.clearRetainingCapacity();
                w.in_snippet = true;
                w.in_select = false;
                for (x.params, 0..) |p, pi| try w.push(.{ .name = p.text(w.src), .kind = .param, .at = p.start, .detail = "snippet parameter", .arg = @intCast(pi), .snippet = x.name.text(w.src), .ty = if (pi < x.types.len) if (x.types[pi]) |ts| ts.text(w.src) else "" else "" });
                try w.walk(x.body, end);
            },
            else => {},
        }
    }

    fn pushItem(w: *Walk, x: *const parse.Each) !void {
        if (x.pat) |pe| {
            // IT1: the names of a tuple or record pattern, read-only (they have no item type of
            // their own in the language server: the pattern is their detail).
            for (try lex.patternBinders(w.a, w.src, pe.toks)) |u|
                try w.push(.{ .name = u.name, .kind = .pattern, .at = u.start, .detail = try std.fmt.allocPrint(w.a, "bound by the pattern `{s}` of an {{#each}}: read-only", .{pe.span.text(w.src)}), .each = x });
        } else try w.push(.{ .name = x.item.text(w.src), .kind = .item, .at = x.item.start, .each = x });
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

/// One use of a cycle of components (D9): the module `from` (its key) uses `<tag>` at `at` of its text `src`.
pub const CycleUse = struct { from: []const u8, tag: []const u8, src: []const u8, at: u32 };

/// The shortest cycle of component uses through the template that `comps` is of, its own use first,
/// or null. A use of a component in its own file is no edge: that is a recursive part (D9).
pub fn useCycle(a: Allocator, sc: *const schemam.Schema, src: []const u8, nodes: []const parse.Node, comps: Components) Allocator.Error!?[]const CycleUse {
    const diagm = @import("diag.zig");
    const module = comps.from;
    // Breadth first from `module`: each use found, the components of its file, and the use that led there.
    const Found = struct { use: CycleUse, comps: Components, up: ?usize };
    var found: std.ArrayList(Found) = .empty;
    for (try componentsUsed(a, src, nodes)) |u| {
        const key = try comps.keyOf(a, u.name) orelse continue;
        if (!std.mem.eql(u8, key, module)) try found.append(a, .{ .use = .{ .from = module, .tag = u.name, .src = src, .at = u.at }, .comps = comps, .up = null });
    }
    var read: std.StringHashMapUnmanaged(void) = .empty;
    var i: usize = 0;
    while (i < found.items.len) : (i += 1) {
        // A template boink cannot read or parse ends the path: it has its own messages.
        const c = try found.items[i].comps.find(a, found.items[i].use.tag) orelse continue;
        if ((try read.getOrPut(a, c.key)).found_existing) continue;
        const text = c.src;
        var d: diagm.Diag = .{ .gpa = a, .file = "", .src = text };
        var ps: parse.Parser = .{ .src = text, .gpa = a, .diag = &d, .schema = sc };
        const file = ps.parseFile() catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Reported => continue,
        };
        for (try componentsUsed(a, text, file.nodes)) |u| {
            const use: CycleUse = .{ .from = c.key, .tag = u.name, .src = text, .at = u.at };
            const key = try c.inside.keyOf(a, u.name) orelse continue;
            if (!std.mem.eql(u8, key, module)) {
                try found.append(a, .{ .use = use, .comps = c.inside, .up = i });
                continue;
            }
            var out: std.ArrayList(CycleUse) = .empty;
            try out.append(a, use);
            var up: ?usize = i;
            while (up) |k| : (up = found.items[k].up) try out.append(a, found.items[k].use);
            std.mem.reverse(CycleUse, out.items);
            return out.items;
        }
    }
    return null;
}

/// What a component declares (`componentDecl`): its value props (`Props`) and its bindable
/// props (`Binds`, CB1), each none when it declares no such record.
pub const Decl = struct { props: []const parse.Field, binds: []const parse.Field };

/// A component a template may use: its tag, its file as messages name it (`Components.fileOf`) and
/// its declaration (`componentDecl` of its text).
pub const Component = struct { name: []const u8, file: []const u8, props: []const parse.Field, binds: []const parse.Field = &.{} };

/// The components that the uses in `nodes` name, each once, for `checkUses`: those whose text
/// `comps` has and declares its props.
pub fn componentsOf(a: Allocator, src: []const u8, nodes: []const parse.Node, comps: Components) Allocator.Error![]const Component {
    var out: std.ArrayList(Component) = .empty;
    next: for (try componentsUsed(a, src, nodes)) |u| {
        for (out.items) |c| if (std.mem.eql(u8, c.name, u.name)) continue :next;
        const c = try comps.find(a, u.name) orelse continue;
        const decl = (if (c.route) |r| try routeDecl(a, c.src, r) else try componentDecl(a, c.src)) orelse continue;
        try out.append(a, .{ .name = u.name, .file = try comps.fileOf(a, c.key), .props = decl.props, .binds = decl.binds });
    }
    return out.items;
}

/// A finding of `checkUses` about one component use.
pub const UseDiag = struct {
    use: Use,
    /// `err`: a prop or bindable prop the component declares and the use does not give (the
    /// component reads it), a value for a bindable prop, or a `bind:` of a name that is not
    /// one. `warning`: an attribute the component does not declare (roc's records are open,
    /// so roc does not object).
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

/// Each component use of `nodes` checked against the `Props` and `Binds` of its component
/// (CB1, docs/BOINK_LAYERS_AND_TEMPLATES.md 4.3): a use of a name not in `comps` is not
/// checked (not a template component, or its declaration is not known). Handlers, `class:`
/// and `style:` on a use, and a `bind:` that is not a path, have their own messages in the
/// generator.
pub fn checkUses(a: Allocator, sc: *const schemam.Schema, src: []const u8, nodes: []const parse.Node, comps: []const Component) Allocator.Error![]const UseDiag {
    var out: std.ArrayList(UseDiag) = .empty;
    for (try componentsUsed(a, src, nodes)) |u| {
        const c = for (comps) |c| {
            if (std.mem.eql(u8, c.name, u.name)) break c;
        } else continue;
        const el = u.el;
        const declared = if (c.props.len == 0) try std.fmt.allocPrint(a, "`{s}` has no props", .{c.name}) else try std.fmt.allocPrint(a, "the props of `{s}` are {s}", .{ c.name, try nameList(a, c.props) });
        const bindable = if (c.binds.len == 0) try std.fmt.allocPrint(a, "`{s}` has no bindable props", .{c.name}) else try std.fmt.allocPrint(a, "its bindable props are {s}", .{try nameList(a, c.binds)});
        for (el.attrs) |at| {
            const kind = gen.kindOf(sc, at);
            if (kind != .plain and kind != .bind) continue;
            const name = if (kind == .bind) at.arg.text(src) else at.name.text(src);
            const d: UseDiag = .{ .use = u, .severity = .err, .start = at.name.start, .end = at.name.end, .prop = name, .message = "" };
            if (kind == .bind) {
                if (hasField(c.binds, name)) continue;
                try out.append(a, withMessage(d, if (hasField(c.props, name))
                    try std.fmt.allocPrint(a, "`{s}` is a value prop of `{s}`: write `{s}={{expr}}`.", .{ name, c.name, name })
                else
                    try std.fmt.allocPrint(a, "`{s}` is not a bindable prop of `{s}` ({s}): {s}.", .{ name, c.name, c.file, bindable })));
            } else if (hasField(c.binds, name)) {
                try out.append(a, withMessage(d, try std.fmt.allocPrint(a, "`{s}` is a bindable prop of `{s}`: give it a path with `bind:{s}={{path}}`.", .{ name, c.name, name })));
            } else if (!hasField(c.props, name)) {
                var w = withMessage(d, try std.fmt.allocPrint(a, "`{s}` is not a prop of `{s}` ({s}): {s}.", .{ name, c.name, c.file, declared }));
                w.severity = .warning;
                try out.append(a, w);
            }
        }
        for ([_]bool{ false, true }) |bind| for (if (bind) c.binds else c.props) |p| {
            for (el.attrs) |at| {
                const kind = gen.kindOf(sc, at);
                if (bind and kind == .bind and std.mem.eql(u8, at.arg.text(src), p.name)) break;
                if (!bind and kind == .plain and std.mem.eql(u8, at.name.text(src), p.name)) break;
            } else try out.append(a, .{
                .use = u,
                .severity = .err,
                .start = el.tag.start,
                .end = el.tag.end,
                .prop = p.name,
                .message = if (bind)
                    try std.fmt.allocPrint(a, "`{s}` takes the bindable prop `{s} : {s}` ({s}): bind it with `bind:{s}={{path}}`.", .{ c.name, p.name, p.ty, c.file, p.name })
                else
                    try std.fmt.allocPrint(a, "`{s}` takes the prop `{s} : {s}` ({s}), and this use does not give it.", .{ c.name, p.name, p.ty, c.file }),
            });
        };
    }
    return out.items;
}

pub fn hasField(fields: []const parse.Field, name: []const u8) bool {
    for (fields) |f| if (std.mem.eql(u8, f.name, name)) return true;
    return false;
}

fn withMessage(d: UseDiag, message: []const u8) UseDiag {
    var x = d;
    x.message = message;
    return x;
}

/// `` `a`, `b` `` of the names of `fields`.
fn nameList(a: Allocator, fields: []const parse.Field) Allocator.Error![]const u8 {
    var list: std.ArrayList(u8) = .empty;
    for (fields, 0..) |p, k| try list.print(a, "{s}`{s}`", .{ if (k == 0) "" else ", ", p.name });
    return list.items;
}

// ---- focus targets: `ctx.focus!("#id")` (KT4, docs/TEMPLATES_DESIGN.md 7) ----

/// The component templates that the tags of one template name. A module is its key (imports.zig),
/// not its tag: `<Badge>` in two files can be two templates.
pub const Components = struct {
    ctx: *anyopaque,
    /// The text of the template with this key, or null.
    textOf: *const fn (ctx: *anyopaque, key: []const u8) ?[]const u8,
    /// RT2: the role and names of the module `key` when it is a route file (a page or a
    /// layout, from the route scan, RT3), else null. A route file is a component whose
    /// `<script>` is not marked `component`.
    route: ?*const fn (ctx: *anyopaque, key: []const u8) ?gen.Route = null,
    /// The template whose tags these are (`at`): its key, and the names that its imports give.
    from: []const u8 = "",
    binds: []const importsm.Binding = &.{},

    /// A component that a tag names.
    pub const Found = struct {
        key: []const u8,
        src: []const u8,
        route: ?gen.Route,
        /// For the tags of `src`.
        inside: Components,
    };

    /// The components for the tags of the template `key` with the text `src`.
    pub fn at(cs: Components, a: Allocator, key: []const u8, src: []const u8) Allocator.Error!Components {
        var x = cs;
        x.from = key;
        x.binds = try importsm.bindingsOf(a, key, try importsm.scanTemplate(a, src));
        return x;
    }

    /// The key of the module that `tag` names, null for one of a package.
    pub fn keyOf(cs: Components, a: Allocator, tag: []const u8) Allocator.Error!?[]const u8 {
        return importsm.resolve(a, cs.from, cs.binds, tag);
    }

    /// The template that `tag` names, null when boink has no text of it.
    pub fn find(cs: Components, a: Allocator, tag: []const u8) Allocator.Error!?Found {
        const key = try cs.keyOf(a, tag) orelse return null;
        const src = cs.textOf(cs.ctx, key) orelse return null;
        return .{ .key = key, .src = src, .route = if (cs.route) |f| f(cs.ctx, key) else null, .inside = try cs.at(a, key, src) };
    }

    /// The file of the template `key` for a message: its name when it is beside this one, else its path.
    pub fn fileOf(cs: Components, a: Allocator, key: []const u8) Allocator.Error![]const u8 {
        const beside = std.mem.eql(u8, importsm.dirOf(key), importsm.dirOf(cs.from));
        return std.mem.concat(a, u8, &.{ if (beside) importsm.lastPart(key) else key, ".boink" });
    }

    /// The slot table of the component `tag` (`componentSlotsWith` of its text), null
    /// without its text or when it is not a component.
    pub fn slotsOf(cs: Components, a: Allocator, tag: []const u8) Allocator.Error!?[]const Slot {
        const c = try cs.find(a, tag) orelse return null;
        return componentSlotsIn(a, c.src, c.inside, 0, c.route != null);
    }
};

/// A finding of `checkFocus`: a focus call whose literal id no element has.
pub const FocusDiag = struct {
    /// The source range of the selector literal (with its quotes).
    start: u32,
    end: u32,
    title: []const u8 = "UNKNOWN ID",
    /// One sentence and a hint, as boink prints it.
    message: []const u8,
};

/// A focus call with a literal id selector: the call's text (`ctx.focus!("#save")`), the id
/// (`save`) and the range of the literal.
const FocusCall = struct { what: []const u8, id: []const u8, start: u32, end: u32 };

/// The element ids boink can see. `open`: an id it cannot see may be there at run time (a
/// dynamic `id={...}` or `id="a-{n}"`, a `{@render Mod.view}` of a plain view, a component
/// whose template it cannot read).
const Ids = struct {
    list: std.ArrayList([]const u8) = .empty,
    open: bool = false,
    /// The keys of the components already read (a component used twice, or by itself, is read once).
    seen: std.ArrayList([]const u8) = .empty,
};

/// The element ids of a template that boink can see (`templateIds`): each id once, in
/// source order. `open`: an id boink cannot see may be there at run time, so a literal id
/// that is not in `ids` is not an error.
pub const TemplateIds = struct { ids: []const []const u8, open: bool };

/// The static `id="..."` of the template's elements: in every block (`{#if}` branches,
/// `{#each}` items, `{#key}`, `{#await}` parts), in its snippets, and in the templates of
/// the components it uses, read through `comps` (a component's elements are in the same
/// document, and the host looks up a selector in the whole document). Open (`Ids`): a
/// dynamic id, a plain view, a component boink cannot read; and a component template
/// itself, whose elements are in the document of a page that boink does not see.
pub fn templateIds(a: Allocator, sc: *const schemam.Schema, src: []const u8, file: parse.File, comps: Components) Allocator.Error!TemplateIds {
    var ids: Ids = .{};
    for (file.scripts) |s| if (s.component) {
        ids.open = true;
    };
    try idsIn(a, sc, src, file.nodes, comps, &ids);
    var names: std.ArrayList([]const u8) = .empty;
    for (ids.list.items) |x| {
        for (names.items) |n| {
            if (std.mem.eql(u8, n, x)) break;
        } else try names.append(a, x);
    }
    return .{ .ids = names.items, .open = ids.open };
}

/// The hint of an unknown id: the nearest id ("Did you mean"), else the list of the ids,
/// else that the template has none. It starts with a space.
pub fn idHint(a: Allocator, ids: []const []const u8, id: []const u8) Allocator.Error![]const u8 {
    const hint = try gen.didYouMean(a, ids, id, "#", "");
    if (hint.len > 0) return hint;
    if (ids.len == 0) return " No element of the template has a static `id`.";
    return std.fmt.allocPrint(a, " The ids are {s}.", .{try schemam.listText(a, ids, "#", "")});
}

/// KT4: each `ctx.focus!("#id")` (also `ctx.focus_last!` and `Ctx.focus!(ctx, "#id")`) in
/// a handler of the template, with a literal id selector, checked against `templateIds`.
/// An id no element has is an error at the literal. Not checked: a selector that is not
/// one literal `#id` (`"#${id}-list"`, `"#a .b"`, a name), and every call of an open
/// template, where the id may exist at run time.
pub fn checkFocus(a: Allocator, sc: *const schemam.Schema, src: []const u8, file: parse.File, comps: Components) Allocator.Error![]const FocusDiag {
    var calls: std.ArrayList(FocusCall) = .empty;
    try focusCallsIn(a, src, file.nodes, &calls);
    if (calls.items.len == 0) return &.{};
    const t = try templateIds(a, sc, src, file, comps);
    if (t.open) return &.{};
    var out: std.ArrayList(FocusDiag) = .empty;
    for (calls.items) |c| {
        for (t.ids) |n| {
            if (std.mem.eql(u8, n, c.id)) break;
        } else try out.append(a, .{
            .start = c.start,
            .end = c.end,
            .message = try std.fmt.allocPrint(a, "`{s}`: no element has `id=\"{s}\"` in this template, its blocks, snippets and components, so the focus would not move.{s}", .{ c.what, c.id, try idHint(a, t.ids, c.id) }),
        });
    }
    return out.items;
}

/// The focus calls of every attribute value (the handlers) of `nodes`, in source order.
fn focusCallsIn(a: Allocator, src: []const u8, nodes: []const parse.Node, out: *std.ArrayList(FocusCall)) Allocator.Error!void {
    for (nodes) |n| switch (n) {
        .element => |el| {
            for (el.attrs) |at| switch (at.value) {
                .expr => |e| try focusCallsOf(a, src, e.toks, if (at.ctx) |c| c.text(src) else "", out),
                .mixed => |parts| for (parts) |p| switch (p) {
                    .expr => |e| try focusCallsOf(a, src, e.toks, "", out),
                    .text => {},
                },
                .none, .text => {},
            };
            try focusCallsIn(a, src, el.kids, out);
        },
        .if_ => |x| {
            for (x.arms) |arm| try focusCallsIn(a, src, arm.body, out);
            if (x.else_) |e| try focusCallsIn(a, src, e, out);
        },
        .each => |x| {
            try focusCallsIn(a, src, x.body, out);
            if (x.else_) |e| try focusCallsIn(a, src, e, out);
        },
        .key => |x| try focusCallsIn(a, src, x.body, out),
        .match_ => |x| for (x.cases) |cs| try focusCallsIn(a, src, cs.body, out),
        .snippet => |x| try focusCallsIn(a, src, x.body, out),
        .await_ => |x| {
            try focusCallsIn(a, src, x.pending, out);
            if (x.then_) |pt| try focusCallsIn(a, src, pt.body, out);
            if (x.catch_) |pt| try focusCallsIn(a, src, pt.body, out);
        },
        else => {},
    };
}

/// The focus calls of one expression: `ctx.focus!("#x")`, where `ctx` is `ctx_name`, the
/// handler's `Ctx` parameter (docs/TEMPLATES_DESIGN.md 4.5.1; empty: none), and
/// `Ctx.focus!(c, "#x")` (`focus_last!` too) whose selector is one string literal `#` and an id.
fn focusCallsOf(a: Allocator, src: []const u8, toks: []const lex.Tok, ctx_name: []const u8, out: *std.ArrayList(FocusCall)) Allocator.Error!void {
    const text = struct {
        fn of(s: []const u8, t: lex.Tok) []const u8 {
            return s[t.start..t.end];
        }
    }.of;
    for (toks, 0..) |t, i| {
        if (i > 0 and toks[i - 1].kind == .dot) continue;
        const method = i + 3 < toks.len and toks[i + 1].kind == .dot and toks[i + 2].kind == .lower and toks[i + 3].kind == .lparen and
            (std.mem.eql(u8, text(src, toks[i + 2]), "focus!") or std.mem.eql(u8, text(src, toks[i + 2]), "focus_last!"));
        if (!method) continue;
        // The selector's token: `ctx.focus!(s)` or `Ctx.focus!(c, s)`.
        const sel: usize = if (t.kind == .lower and ctx_name.len > 0 and std.mem.eql(u8, text(src, t), ctx_name))
            i + 4
        else if (t.kind == .upper and std.mem.eql(u8, text(src, t), "Ctx") and i + 5 < toks.len and toks[i + 5].kind == .comma)
            i + 6
        else
            continue;
        if (sel + 1 >= toks.len or toks[sel].kind != .str or toks[sel + 1].kind != .rparen or toks[sel + 1].virtual) continue;
        const lit = text(src, toks[sel]);
        // One piece, `"#id"`: an interpolation splits the literal into pieces.
        if (lit.len < 4 or lit[0] != '"' or lit[lit.len - 1] != '"' or lit[1] != '#') continue;
        const id = lit[2 .. lit.len - 1];
        const plain = for (id) |c| {
            if (!(std.ascii.isAlphanumeric(c) or c == '_' or c == '-')) break false;
        } else true;
        if (!plain) continue;
        try out.append(a, .{ .what = src[t.start..toks[sel + 1].end], .id = id, .start = toks[sel].start, .end = toks[sel].end });
    }
}

/// The static ids of `nodes` (and of the components they use) into `ids`.
fn idsIn(a: Allocator, sc: *const schemam.Schema, src: []const u8, nodes: []const parse.Node, comps: Components, ids: *Ids) Allocator.Error!void {
    for (nodes) |n| switch (n) {
        .element => |el| {
            const tag = el.tag.text(src);
            if (isComponentTag(tag)) {
                try componentIds(a, sc, tag, comps, ids);
            } else for (el.attrs) |at| {
                if (at.form != .plain or !std.mem.eql(u8, at.name.text(src), "id")) continue;
                switch (at.value) {
                    .text => |x| try ids.list.append(a, try gen.decode(a, x.text(src))),
                    .expr, .mixed => ids.open = true,
                    .none => {},
                }
            }
            try idsIn(a, sc, src, el.kids, comps, ids);
        },
        .if_ => |x| {
            for (x.arms) |arm| try idsIn(a, sc, src, arm.body, comps, ids);
            if (x.else_) |e| try idsIn(a, sc, src, e, comps, ids);
        },
        .each => |x| {
            try idsIn(a, sc, src, x.body, comps, ids);
            if (x.else_) |e| try idsIn(a, sc, src, e, comps, ids);
        },
        .key => |x| try idsIn(a, sc, src, x.body, comps, ids),
        .match_ => |x| for (x.cases) |cs| try idsIn(a, sc, src, cs.body, comps, ids),
        .snippet => |x| try idsIn(a, sc, src, x.body, comps, ids),
        .await_ => |x| {
            try idsIn(a, sc, src, x.pending, comps, ids);
            if (x.then_) |pt| try idsIn(a, sc, src, pt.body, comps, ids);
            if (x.catch_) |pt| try idsIn(a, sc, src, pt.body, comps, ids);
        },
        // `{@render Mod.view}`: a plain view, whose ids boink does not see. A snippet's
        // elements are in its `{#snippet}`.
        .render => |x| if (x.e.toks.len > 0 and x.e.toks[0].kind == .upper) {
            ids.open = true;
        } else if (x.fallback) |f| try idsIn(a, sc, src, f, comps, ids),
        .text, .expr, .const_ => {},
    };
}

/// The ids of the component `tag`, once: its template read through `comps`. A template
/// boink cannot read or parse makes the ids open.
fn componentIds(a: Allocator, sc: *const schemam.Schema, tag: []const u8, comps: Components, ids: *Ids) Allocator.Error!void {
    const diagm = @import("diag.zig");
    const c = try comps.find(a, tag) orelse {
        ids.open = true;
        return;
    };
    for (ids.seen.items) |s| if (std.mem.eql(u8, s, c.key)) return;
    try ids.seen.append(a, c.key);
    const text = c.src;
    var d: diagm.Diag = .{ .gpa = a, .file = "", .src = text };
    var ps: parse.Parser = .{ .src = text, .gpa = a, .diag = &d, .schema = sc };
    const file = ps.parseFile() catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Reported => {
            ids.open = true;
            return;
        },
    };
    try idsIn(a, sc, text, file.nodes, c.inside, ids);
}

/// The `Props` and `Binds` of a component template (the text of `Tag.boink`): the fields of
/// each, none when it declares no such record; null when the text is not a component (no
/// `component` script), or does not parse, or either is not a record.
pub fn componentDecl(a: Allocator, src: []const u8) Allocator.Error!?Decl {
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
        var out: Decl = .{ .props = &.{}, .binds = &.{} };
        for (info.aliases) |al| {
            if (std.mem.eql(u8, al.name, "Props")) out.props = try parse.recordFields(a, al.body) orelse return null;
            if (std.mem.eql(u8, al.name, "Binds")) out.binds = try parse.recordFields(a, al.body) orelse return null;
        }
        return out;
    }
    return null;
}

// ---- slots: component children (JF7) ----

/// A slot of a component: a `{@render name(args)}` or `{#render name(args)}...{/render}` of
/// its template whose `name` is not a snippet of the template. `params`: its number of
/// arguments. `root`: one of its renders is in a block body or at the top of the
/// template, not a child of an element (a branch, an item, a part, the root), so the
/// content a use gives must be one root there; or the template forwards it as a root of the
/// content of such a slot of another component (`componentSlotsWith`). `fallback`: the `{:else}` of a `{#render}` gives content when the use gives none. `at`: the
/// first render.
/// `dynamic`: it takes arguments, or a render of it is in an `{#each}`, a snippet or the content
/// of a use (a forward): its content is a function of the arguments and the env depth (C4).
/// `via`: the component whose one-root slot makes this a one-root slot (a forward), "" when a
/// render of its own does.
pub const Slot = struct { name: []const u8, params: u32, root: bool, fallback: bool, at: u32, dynamic: bool = false, via: []const u8 = "", args: []const u8 = "" };

/// The default slot: the content between the tags of a use.
pub const default_slot = "children";

/// The slots of a component template (the text of `Tag.boink`), in source order, each once;
/// null when the text is not a component or does not parse.
pub fn componentSlots(a: Allocator, src: []const u8) Allocator.Error!?[]const Slot {
    return componentSlotsIn(a, src, null, 0, false);
}

/// `componentSlots` with the sources of the components the template uses: a slot that the
/// template forwards as a root of the content of a one-root slot of another component is a
/// one-root slot too (`root`), so its own content is checked at its use.
pub fn componentSlotsWith(a: Allocator, src: []const u8, comps: ?Components) Allocator.Error!?[]const Slot {
    return componentSlotsIn(a, src, comps, 0, false);
}

/// What a route file declares (RT2), as `componentDecl` gives a component's: its bindable
/// props are the fields of its `Model` and one per layout above it, its value props
/// `params` (when its segments have parameters), `route` and `nav`. Null when it does not
/// parse or `Model` is not a record.
pub fn routeDecl(a: Allocator, src: []const u8, r: gen.Route) Allocator.Error!?Decl {
    const diagm = @import("diag.zig");
    var d: diagm.Diag = .{ .gpa = a, .file = "", .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d };
    const file = ps.parseFile() catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Reported => return null,
    };
    var binds: std.ArrayList(parse.Field) = .empty;
    for (file.scripts) |s| if (!s.module) {
        const info = try parse.scanScript(a, src, s.body);
        for (info.aliases) |al| if (std.mem.eql(u8, al.name, "Model")) {
            try binds.appendSlice(a, try parse.recordFields(a, al.body) orelse return null);
        };
    };
    for (r.layouts) |l| try binds.append(a, .{ .name = l.name, .ty = try std.fmt.allocPrint(a, "{s}.Model", .{l.module}) });
    var props: std.ArrayList(parse.Field) = .empty;
    if (r.params.len > 0) try props.append(a, .{ .name = "params", .ty = r.params });
    try props.append(a, .{ .name = "route", .ty = "Route" });
    try props.append(a, .{ .name = "nav", .ty = "Router.Nav" });
    return .{ .props = props.items, .binds = binds.items };
}

/// `componentSlotsWith`, and with `route` the text is a route file (RT2), a component whose
/// `<script>` is not marked `component` (a layout's `{@render children()}`).
pub fn componentSlotsAs(a: Allocator, src: []const u8, comps: ?Components, route: bool) Allocator.Error!?[]const Slot {
    return componentSlotsIn(a, src, comps, 0, route);
}

/// `depth`: the uses followed so far (a limit, so that a cycle of templates ends).
fn componentSlotsIn(a: Allocator, src: []const u8, comps: ?Components, depth: u8, route: bool) Allocator.Error!?[]const Slot {
    const diagm = @import("diag.zig");
    var d: diagm.Diag = .{ .gpa = a, .file = "", .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d };
    const file = ps.parseFile() catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Reported => return null,
    };
    // A route file is a component with or without a `<script>` (RT2).
    var is_comp = route;
    for (file.scripts) |sc| if (!sc.module and sc.component) {
        is_comp = true;
    };
    if (!is_comp) return null;
    var snips: std.ArrayList([]const u8) = .empty;
    try snippetNames(a, src, file.nodes, &snips);
    var out: std.ArrayList(Slot) = .empty;
    try slotsIn(a, src, file.nodes, snips.items, true, false, &out, .{ .comps = comps, .depth = depth, .nodes = file.nodes, .values = try valueNames(a, src, file, route) });
    return out.items;
}

/// The names that a call `name(args)` in a component calls that are not slots, except the
/// template names of a place (docs/RENDER_VALUE_DESIGN.md 3.2 step 2, `Gen.callsValue`):
/// the `<script>` definitions, the imported values, the props, binds and fields, `model`.
fn valueNames(a: Allocator, src: []const u8, file: parse.File, route: bool) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    try out.append(a, "model");
    if (route) try out.appendSlice(a, &.{ "params", "route", "nav" });
    for (file.scripts) |s| {
        const info = try parse.scanScript(a, src, s.body);
        for (info.names) |n| try out.append(a, n.text(src));
        var exposed: std.ArrayList(gen.Exposed) = .empty;
        for (info.imports) |line| {
            try gen.exposedNames(a, line, &exposed);
            if (gen.embedName(line)) |n| try out.append(a, n);
        }
        for (exposed.items) |x| try out.append(a, x.name);
        if (s.module) continue;
        for (info.aliases) |al| if (std.mem.eql(u8, al.name, "Props") or std.mem.eql(u8, al.name, "Binds") or std.mem.eql(u8, al.name, "Model")) {
            for (try parse.recordFields(a, al.body) orelse &.{}) |f| try out.append(a, f.name);
        };
    }
    return out.items;
}

/// Step 2 of 3.2: a call of `name` at `at` is a value, not a slot.
fn callsValue(a: Allocator, src: []const u8, cx: SlotCx, name: []const u8, at: u32) Allocator.Error!bool {
    for (cx.values) |v| if (std.mem.eql(u8, v, name)) return true;
    return find(try scopeAt(a, src, cx.nodes, at), name) != null;
}

/// The names of the snippets of a template: not those at a component use (slot content).
pub fn snippetNames(a: Allocator, src: []const u8, nodes: []const parse.Node, out: *std.ArrayList([]const u8)) Allocator.Error!void {
    for (nodes) |n| switch (n) {
        .snippet => |x| {
            try out.append(a, x.name.text(src));
            try snippetNames(a, src, x.body, out);
        },
        .element => |el| if (!isComponentTag(el.tag.text(src))) try snippetNames(a, src, el.kids, out),
        else => try forBodies(a, src, n, out, snippetNames),
    };
}

/// `f` on each body of a block node (its arms, items, parts, a render's fallback).
fn forBodies(a: Allocator, src: []const u8, n: parse.Node, out: anytype, comptime f: anytype) Allocator.Error!void {
    switch (n) {
        .if_ => |x| {
            for (x.arms) |arm| try f(a, src, arm.body, out);
            if (x.else_) |e| try f(a, src, e, out);
        },
        .each => |x| {
            try f(a, src, x.body, out);
            if (x.else_) |e| try f(a, src, e, out);
        },
        .key => |x| try f(a, src, x.body, out),
        .await_ => |x| {
            try f(a, src, x.pending, out);
            if (x.then_) |pt| try f(a, src, pt.body, out);
            if (x.catch_) |pt| try f(a, src, pt.body, out);
        },
        .render => |x| if (x.fallback) |fb| try f(a, src, fb, out),
        .match_ => |x| for (x.cases) |cs| try f(a, src, cs.body, out),
        .element, .snippet, .text, .expr, .const_ => {},
    }
}

/// The name and arguments of `name(args)`, the form of a slot render; null for another form.
pub fn callOf(src: []const u8, e: parse.Expr) ?struct { name: []const u8, args: u32 } {
    const t = e.toks;
    if (t.len < 3 or t[0].kind != .lower or t[1].kind != .lparen or lex.matching(t, 1) != t.len - 1) return null;
    var args: u32 = 0;
    var k: usize = 2;
    while (k < t.len - 1) {
        const end = lex.findTop(t[0 .. t.len - 1], k, .comma) orelse t.len - 1;
        if (end > k) args += 1;
        k = end + 1;
    }
    return .{ .name = src[t[0].start..t[0].end], .args = args };
}

/// The text between the parentheses of `name(args)` (`callOf`), "" for no arguments.
fn callArgsText(src: []const u8, e: parse.Expr) []const u8 {
    const t = e.toks;
    if (t.len < 4) return "";
    return std.mem.trim(u8, src[t[2].start..t[t.len - 1].start], " \t\r\n");
}

/// The source range of argument `k` of `name(args)` (`callOf`).
pub fn callArg(e: parse.Expr, k: u32) ?parse.Span {
    const t = e.toks;
    if (t.len < 3) return null;
    var n: u32 = 0;
    var i: usize = 2;
    while (i < t.len - 1) {
        const end = lex.findTop(t[0 .. t.len - 1], i, .comma) orelse t.len - 1;
        if (end > i) {
            if (n == k) return .{ .start = t[i].start, .end = t[end - 1].end };
            n += 1;
        }
        i = end + 1;
    }
    return null;
}

/// The first render of `name(...)` in `nodes`: where a component renders its slot `name`.
pub const RenderFind = struct { name: []const u8, found: ?parse.Render = null };

pub fn slotRender(a: Allocator, src: []const u8, nodes: []const parse.Node, out: *RenderFind) Allocator.Error!void {
    for (nodes) |n| {
        if (out.found != null) return;
        switch (n) {
            .render => |x| {
                if (callOf(src, x.e)) |c| if (std.mem.eql(u8, c.name, out.name)) {
                    out.found = x;
                    return;
                };
                try forBodies(a, src, n, out, slotRender);
            },
            .element => |el| try slotRender(a, src, el.kids, out),
            .snippet => |x| try slotRender(a, src, x.body, out),
            else => try forBodies(a, src, n, out, slotRender),
        }
    }
}

/// The nodes of a body that count as its roots: not white space, snippets or constants.
pub fn rootsOf(src: []const u8, nodes: []const parse.Node, out: *std.ArrayList(*const parse.Node), a: Allocator) Allocator.Error!void {
    for (nodes) |*n| switch (n.*) {
        .text => |t| if (!isWs(t.text(src))) try out.append(a, n),
        .snippet, .const_ => {},
        else => try out.append(a, n),
    };
}

/// `nodes`: the whole template, for `scopeAt`. `values`: `valueNames` of the template.
const SlotCx = struct { comps: ?Components = null, depth: u8 = 0, nodes: []const parse.Node = &.{}, values: []const []const u8 = &.{} };

/// The slots of this template that are roots of `content`, the content of the slot `to` of
/// the component whose slots are `theirs`: when `to` takes one root, they take one root.
fn forwardRoots(a: Allocator, src: []const u8, content: []const parse.Node, tag: []const u8, to: []const u8, theirs: []const Slot, out: *std.ArrayList(Slot)) Allocator.Error!void {
    const sl = slotNamed(theirs, to) orelse return;
    if (!sl.root) return;
    var roots: std.ArrayList(*const parse.Node) = .empty;
    try rootsOf(src, content, &roots, a);
    for (roots.items) |r| if (r.* == .render) if (callOf(src, r.render.e)) |c| for (out.items) |*own| {
        if (!std.mem.eql(u8, own.name, c.name) or own.root) continue;
        own.root = true;
        own.via = tag;
    };
}

fn slotsIn(a: Allocator, src: []const u8, nodes: []const parse.Node, snips: []const []const u8, body: bool, deep: bool, out: *std.ArrayList(Slot), cx: SlotCx) Allocator.Error!void {
    for (nodes) |*n| switch (n.*) {
        .render => |x| {
            const c = callOf(src, x.e) orelse continue;
            for (snips) |sn| {
                if (std.mem.eql(u8, sn, c.name)) break;
            } else if (!try callsValue(a, src, cx, c.name, x.e.span.start)) {
                // Not a child of an element: the root of a block (the generator lowers each
                // node of a block body alone, so an `{#if}` without `{:else}` shows each root by itself).
                const root = body;
                for (out.items) |*sl| {
                    if (!std.mem.eql(u8, sl.name, c.name)) continue;
                    sl.root = sl.root or root;
                    sl.fallback = sl.fallback or x.fallback != null;
                    sl.dynamic = sl.dynamic or deep;
                    break;
                } else try out.append(a, .{ .name = c.name, .params = c.args, .root = root, .fallback = x.fallback != null, .at = x.open, .dynamic = deep or c.args > 0, .args = callArgsText(src, x.e) });
            }
            if (x.fallback) |f| try slotsIn(a, src, f, snips, true, deep, out, cx);
        },
        // Content at a use of another component: a render there forwards a slot of this
        // template (C3). The top of the content is a list, not a block's root.
        .element => |el| if (!isComponentTag(el.tag.text(src))) try slotsIn(a, src, el.kids, snips, false, deep, out, cx) else {
            for (el.kids) |*k| switch (k.*) {
                .snippet => |x| try slotsIn(a, src, x.body, snips, false, true, out, cx),
                else => try slotsIn(a, src, k[0..1], snips, false, true, out, cx),
            };
            // A forward into a one-root slot of the component used here.
            const cs = cx.comps orelse continue;
            if (cx.depth >= 16) continue;
            const c = try cs.find(a, el.tag.text(src)) orelse continue;
            const theirs = (try componentSlotsIn(a, c.src, c.inside, cx.depth + 1, c.route != null)) orelse continue;
            try forwardRoots(a, src, el.kids, el.tag.text(src), default_slot, theirs, out);
            for (el.kids) |k| if (k == .snippet) try forwardRoots(a, src, k.snippet.body, el.tag.text(src), k.snippet.name.text(src), theirs, out);
        },
        .snippet => |x| try slotsIn(a, src, x.body, snips, true, true, out, cx),
        .if_ => |x| {
            for (x.arms) |arm| try slotsIn(a, src, arm.body, snips, true, deep, out, cx);
            if (x.else_) |e| try slotsIn(a, src, e, snips, true, deep, out, cx);
        },
        .each => |x| {
            try slotsIn(a, src, x.body, snips, true, true, out, cx);
            if (x.else_) |e| try slotsIn(a, src, e, snips, true, deep, out, cx);
        },
        .key => |x| try slotsIn(a, src, x.body, snips, true, deep, out, cx),
        .match_ => |x| for (x.cases) |cs| try slotsIn(a, src, cs.body, snips, true, deep, out, cx),
        .await_ => |x| {
            try slotsIn(a, src, x.pending, snips, true, deep, out, cx);
            if (x.then_) |pt| try slotsIn(a, src, pt.body, snips, true, deep, out, cx);
            if (x.catch_) |pt| try slotsIn(a, src, pt.body, snips, true, deep, out, cx);
        },
        .text, .expr, .const_ => {},
    };
}

/// A finding of `checkSlots` about the content of one component use.
pub const SlotDiag = struct {
    /// The source range it is about: a snippet's name, the first root of the content, or the tag.
    start: u32,
    end: u32,
    title: []const u8 = "SLOT",
    /// One sentence, as boink prints it.
    message: []const u8,
};

/// The content of the use `el` of the component `name` (its file is `file`) checked against its `slots`
/// (`componentSlots`): the loose content (not snippets) is the slot `children`, and each
/// `{#snippet x(...)}` that is a child of the use is the slot `x`.
pub fn checkSlots(a: Allocator, src: []const u8, el: *const parse.Element, name: []const u8, file: []const u8, slots: []const Slot) Allocator.Error![]const SlotDiag {
    var out: std.ArrayList(SlotDiag) = .empty;
    var list: std.ArrayList(u8) = .empty;
    for (slots, 0..) |sl, k| try list.print(a, "{s}`{s}`", .{ if (k == 0) "" else ", ", sl.name });
    const has = if (slots.len == 0) try std.fmt.allocPrint(a, "`{s}` renders no slot", .{name}) else try std.fmt.allocPrint(a, "the slots of `{s}` are {s}", .{ name, list.items });
    var loose: std.ArrayList(*const parse.Node) = .empty;
    var given: std.ArrayList(struct { name: []const u8, at: u32 }) = .empty;
    for (el.kids) |*n| switch (n.*) {
        .snippet => |*x| {
            const sname = x.name.text(src);
            const span = .{ .start = x.name.start, .end = x.name.end };
            for (given.items) |g| {
                if (!std.mem.eql(u8, g.name, sname)) continue;
                try out.append(a, .{ .start = span.start, .end = span.end, .message = try std.fmt.allocPrint(a, "`{s}` is given twice to `{s}`: a second `{{#snippet {s}}}` at this use. Keep one.", .{ sname, name, sname }) });
                break;
            } else try given.append(a, .{ .name = sname, .at = x.open });
            const sl = slotNamed(slots, sname) orelse {
                try out.append(a, .{ .start = span.start, .end = span.end, .message = try std.fmt.allocPrint(a, "`{s}` has no slot `{s}` ({s}): {s}.", .{ name, sname, file, has }) });
                continue;
            };
            if (sl.params != x.params.len) try out.append(a, .{ .start = span.start, .end = span.end, .message = try std.fmt.allocPrint(a, "The slot `{s}` of `{s}` gives {d} argument(s) ({s}), and this snippet takes {d}.", .{ sname, name, sl.params, file, x.params.len }) });
            if (sl.root) try checkRoots(a, src, x.body, sl, name, file, &out);
        },
        .const_ => {},
        .text => |t| if (!isWs(t.text(src))) try loose.append(a, n),
        else => try loose.append(a, n),
    };
    if (loose.items.len > 0) {
        const at = nodeStart(loose.items[0].*);
        for (given.items) |g| if (std.mem.eql(u8, g.name, default_slot)) {
            try out.append(a, .{ .start = at, .end = at + 1, .message = try std.fmt.allocPrint(a, "`children` is given twice to `{s}`: as the content of this use and as a `{{#snippet children()}}` at this use. Keep one.", .{name}) });
            break;
        };
        if (slotNamed(slots, default_slot)) |sl| {
            if (sl.params != 0) try out.append(a, .{ .start = at, .end = at + 1, .message = try std.fmt.allocPrint(a, "The slot `children` of `{s}` gives {d} argument(s) ({s}): write the content as `{{#snippet children(...)}}`.", .{ name, sl.params, file }) });
            if (sl.root) try checkRoots(a, src, el.kids, sl, name, file, &out);
        } else try out.append(a, .{ .start = at, .end = at + 1, .message = try std.fmt.allocPrint(a, "`{s}` has no `{{@render children()}}` ({s}), so a use of it has no content: {s}.", .{ name, file, has }) });
    }
    // A slot with no fallback is required: the use gives it content (SR1).
    for (slots) |sl| {
        if (sl.fallback) continue;
        const is_given = if (std.mem.eql(u8, sl.name, default_slot)) loose.items.len > 0 else blk: {
            for (given.items) |g| if (std.mem.eql(u8, g.name, sl.name)) break :blk true;
            break :blk false;
        };
        if (is_given) continue;
        const how = if (std.mem.eql(u8, sl.name, default_slot) and sl.params == 0)
            try std.fmt.allocPrint(a, "give content between the tags, or write `{{#render children()}}{{:else}}...{{/render}}` in {s} to make the slot optional", .{file})
        else
            try std.fmt.allocPrint(a, "give it with `{{#snippet {s}(...)}}` in this use, or write `{{#render {s}({s})}}{{:else}}...{{/render}}` in {s} to make the slot optional", .{ sl.name, sl.name, sl.args, file });
        try out.append(a, .{ .start = el.tag.start, .end = el.tag.end, .message = try std.fmt.allocPrint(a, "`{s}` renders the slot `{s}` with no fallback, so a use must give it content: {s}.", .{ name, sl.name, how }) });
    }
    return out.items;
}

/// Only white space (`Gen.isWs`).
fn isWs(t: []const u8) bool {
    return std.mem.trim(u8, t, " \t\r\n").len == 0;
}

fn slotNamed(slots: []const Slot, name: []const u8) ?Slot {
    for (slots) |sl| if (std.mem.eql(u8, sl.name, name)) return sl;
    return null;
}

/// A slot that is the root of a block takes content of one root.
fn checkRoots(a: Allocator, src: []const u8, nodes: []const parse.Node, sl: Slot, name: []const u8, file: []const u8, out: *std.ArrayList(SlotDiag)) Allocator.Error!void {
    var roots: std.ArrayList(*const parse.Node) = .empty;
    try rootsOf(src, nodes, &roots, a);
    if (roots.items.len <= 1) return;
    const second = nodeStart(roots.items[1].*);
    const why = if (sl.via.len == 0) try std.fmt.allocPrint(a, "is the root of a block ({s})", .{file}) else try std.fmt.allocPrint(a, "goes into a slot of `{s}` that is the root of a block ({s})", .{ sl.via, file });
    try out.append(a, .{ .start = second, .end = second + 1, .message = try std.fmt.allocPrint(a, "The slot `{s}` of `{s}` {s}, so its content is one element or block: it has {d} roots. Wrap them in one element, for example `<div>...</div>`.", .{ sl.name, name, why, roots.items.len }) });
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
        .match_ => |x| for (x.cases) |cs| try usesIn(a, src, cs.body, out),
        .snippet => |x| try usesIn(a, src, x.body, out),
        .render => |x| if (x.fallback) |f| try usesIn(a, src, f, out),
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
        .match_ => |x| x.open,
    };
}

test "componentSlotsWith: a slot forwarded into a one-root slot of another component takes one root (JF7)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const card = "<script lang=\"roc\" component>\nBinds : { open : Bool }\n</script>\n<section><h2>{@render header()}</h2>{#if open}{@render children()}{/if}</section>\n";
    const mid = "<script lang=\"roc\" component>\nimport Card\nBinds : { c : Card.Binds }\n</script>\n<div><Card bind:open={c.open}>{#snippet header()}{#render top()}{:else}{/render}{/snippet}{@render children()}</Card><p>{#render foot()}{:else}{/render}</p></div>\n";
    const R = struct {
        card: []const u8,
        fn read(p: *anyopaque, name: []const u8) ?[]const u8 {
            const r: *@This() = @ptrCast(@alignCast(p));
            return if (std.mem.eql(u8, name, "Card")) r.card else null;
        }
    };
    var r: R = .{ .card = card };
    const slots = (try componentSlotsWith(a, mid, .{ .ctx = &r, .textOf = R.read })).?;
    try std.testing.expectEqual(@as(usize, 3), slots.len);
    // `top` goes into `header`, a child of an element: any number of roots.
    try std.testing.expectEqualStrings("top", slots[0].name);
    try std.testing.expect(!slots[0].root);
    try std.testing.expectEqualStrings("children", slots[1].name);
    try std.testing.expect(slots[1].root);
    try std.testing.expectEqualStrings("Card", slots[1].via);
    try std.testing.expect(!slots[2].root);
    // Without the sources, a forward is not followed.
    try std.testing.expect(!(try componentSlots(a, mid)).?[1].root);
    var d: @import("diag.zig").Diag = .{ .gpa = a, .file = "", .src = "" };
    const use = "<main><Mid bind:c={m}><p>a</p><p>b</p></Mid></main>";
    d.src = use;
    var ps: parse.Parser = .{ .src = use, .gpa = a, .diag = &d };
    const file = try ps.parseFile();
    const found = try checkSlots(a, use, &file.nodes[0].element.kids[0].element, "Mid", "Mid.boink", slots);
    try std.testing.expectEqual(@as(usize, 1), found.len);
    try std.testing.expect(std.mem.indexOf(u8, found[0].message, "goes into a slot of `Card` that is the root of a block (Mid.boink)") != null);
}

test "scopeAt: the content of a slot sees the names around the use and its arguments (JF7)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const diagm = @import("diag.zig");
    const src = "<ul>{#each rows as r (r.id)}<Items bind:items={r.it}>{#snippet row(item, i)}<b>{item}</b>{/snippet}<p>{r}</p></Items>{/each}</ul>\n{#snippet own(x)}<i>{x}</i>{/snippet}";
    var d: diagm.Diag = .{ .gpa = a, .file = "", .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d };
    const file = try ps.parseFile();
    const in_slot = try scopeAt(a, src, file.nodes, @intCast(std.mem.indexOf(u8, src, "{item}").? + 1));
    try std.testing.expect(!in_slot.in_snippet);
    try std.testing.expectEqual(@as(usize, 3), in_slot.names.len);
    try std.testing.expect(find(in_slot, "r").?.kind == .item);
    const i = find(in_slot, "i").?;
    try std.testing.expect(i.kind == .param and i.arg == 1);
    try std.testing.expectEqualStrings("row", i.snippet);
    try std.testing.expectEqualStrings("Items", i.comp);
    // The loose content of the use: the names around it only.
    const loose = try scopeAt(a, src, file.nodes, @intCast(std.mem.indexOf(u8, src, "{r}").? + 1));
    try std.testing.expectEqual(@as(usize, 1), loose.names.len);
    // A snippet of the template: its parameters only.
    const own = try scopeAt(a, src, file.nodes, @intCast(std.mem.indexOf(u8, src, "{x}").? + 1));
    try std.testing.expect(own.in_snippet and own.names.len == 1 and own.names[0].comp.len == 0);
    try std.testing.expectEqualStrings("own", own.names[0].snippet);
    // The slot's render in a component, and its arguments.
    const comp = "<ul>{#each items as it, n (it.id)}<li>{#render row(it, n + 1)}{:else}<b>none</b>{/render}</li>{/each}</ul>";
    var d2: diagm.Diag = .{ .gpa = a, .file = "", .src = comp };
    var ps2: parse.Parser = .{ .src = comp, .gpa = a, .diag = &d2 };
    const cfile = try ps2.parseFile();
    var rf: RenderFind = .{ .name = "row" };
    try slotRender(a, comp, cfile.nodes, &rf);
    try std.testing.expectEqualStrings("it", callArg(rf.found.?.e, 0).?.text(comp));
    try std.testing.expectEqualStrings("n + 1", callArg(rf.found.?.e, 1).?.text(comp));
    try std.testing.expect(callArg(rf.found.?.e, 2) == null);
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

test "scopeAt: the payload names of a `{:case}` in its guard and body only (JF5)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const diagm = @import("diag.zig");
    const src =
        \\<script lang="roc">
        \\Model : { q : [Loaded(Str, U64), Failed(Str), Idle], n : U64 }
        \\</script>
        \\<div>{#match q}{:case Loaded(title, { id, n: count }) as l}<p>{title}</p>{:case Failed(e) if e != ""}<i>{e}</i>{:case _}<b>{n}</b>{/match}</div>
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
                if (b.kind != .payload) try out.appendSlice(al, "?");
            }
            return out.items;
        }
    };
    try std.testing.expectEqualStrings("", try at.names(a, src, file, "q}", 0));
    try std.testing.expectEqualStrings("title id count l", try at.names(a, src, file, "{title}", 1));
    try std.testing.expectEqualStrings("e", try at.names(a, src, file, "e != ", 0));
    // The tag and argument of a whole argument only (the language server's hover types it).
    const r = try scopeAt(a, src, file.nodes, @intCast(std.mem.indexOf(u8, src, "{title}").? + 1));
    try std.testing.expectEqualStrings("Loaded", r.names[0].tag);
    try std.testing.expectEqual(@as(u32, 0), r.names[0].arg);
    try std.testing.expectEqualStrings("", r.names[1].tag);
    try std.testing.expectEqualStrings("e", try at.names(a, src, file, "{e}", 1));
    try std.testing.expectEqualStrings("", try at.names(a, src, file, "{n}", 1));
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
        \\<main><Counter bind:on={on} />{#if on}<Panel />{/if}{#each xs as x (x)}<Row />{/each}<b>{@render s()}</b></main>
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
    try std.testing.expectEqual(@as(u32, @intCast(std.mem.indexOf(u8, src, "Counter bind").?)), uses[0].at);
}

test "checkUses: a missing prop or bind is an error at the tag, an unknown prop a warning at its name; a value for a bind, a bind of a value prop or of no name is an error (CB1)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const diagm = @import("diag.zig");
    const counter =
        \\<script lang="roc" component>
        \\Binds : { count : I64, seen : Bool }
        \\
        \\Props : { label : Str, step : I64 }
        \\</script>
        \\<b>{label}: {count}</b>
    ;
    const decl = (try componentDecl(a, counter)).?;
    try std.testing.expectEqual(@as(usize, 2), decl.props.len);
    try std.testing.expectEqualStrings("step", decl.props[1].name);
    try std.testing.expectEqualStrings("I64", decl.props[1].ty);
    try std.testing.expectEqualStrings("seen", decl.binds[1].name);
    // Not a component: nothing to check against.
    try std.testing.expect(try componentDecl(a, "<script lang=\"roc\">\nModel : { n : I64 }\n</script>\n<p>{n}</p>\n") == null);
    const src =
        \\<script lang="roc">
        \\Model : { n : I64, s : Bool, xs : List(I64) }
        \\</script>
        \\<main><Counter bind:count={n} bind:seen={s} label="a" step={1} />{#each xs as x (x)}<Counter bind:count={x} bind:label={s} bind:zap={s} seen={s} label="b" colour="red" />{/each}<Other zap={1} /></main>
    ;
    var d: diagm.Diag = .{ .gpa = a, .file = "T.boink", .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d, .schema = &schemam.html };
    const file = try ps.parseFile();
    const uses = try componentsUsed(a, src, file.nodes);
    try std.testing.expectEqual(@as(usize, 3), uses.len);
    try std.testing.expectEqualStrings("Counter", uses[1].el.tag.text(src));
    try std.testing.expectEqual(uses[1].at, uses[1].el.tag.start);
    const ds = try checkUses(a, &schemam.html, src, file.nodes, &.{.{ .name = "Counter", .file = "Counter.boink", .props = decl.props, .binds = decl.binds }});
    const want = [_]struct { sev: @TypeOf(ds[0].severity), at: []const u8, msg: []const u8 }{
        .{ .sev = .err, .at = "bind:label", .msg = "`label` is a value prop of `Counter`: write `label={expr}`." },
        .{ .sev = .err, .at = "bind:zap", .msg = "`zap` is not a bindable prop of `Counter` (Counter.boink): its bindable props are `count`, `seen`." },
        .{ .sev = .err, .at = "seen", .msg = "`seen` is a bindable prop of `Counter`: give it a path with `bind:seen={path}`." },
        .{ .sev = .warning, .at = "colour", .msg = "`colour` is not a prop of `Counter` (Counter.boink): the props of `Counter` are `label`, `step`." },
        .{ .sev = .err, .at = "Counter", .msg = "`Counter` takes the prop `step : I64` (Counter.boink), and this use does not give it." },
        .{ .sev = .err, .at = "Counter", .msg = "`Counter` takes the bindable prop `seen : Bool` (Counter.boink): bind it with `bind:seen={path}`." },
    };
    try std.testing.expectEqual(want.len, ds.len);
    for (want, ds) |w, x| {
        try std.testing.expect(w.sev == x.severity);
        try std.testing.expectEqualStrings(w.at, src[x.start..x.end]);
        try std.testing.expectEqualStrings(w.msg, x.message);
        try std.testing.expectEqual(uses[1].at, x.use.at);
    }
}

test "componentSlots and checkSlots: slots by their renders; unknown, twice, arguments and roots (JF7)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const diagm = @import("diag.zig");
    // A snippet of its own (`row`) is not a slot; `children` is the root of an `{#if}` body,
    // `header` has a fallback, `item` an argument and is in an element (not a root); `inner`
    // is forwarded in the content of `Other` (C3), at its top (a list, not a root).
    const panel =
        \\<script lang="roc" component>
        \\Binds : { open : Bool, xs : List(Str) }
        \\</script>
        \\<section>{#snippet row(x)}<b>{x}</b>{/snippet}<header>{#render header()}{:else}<b>T</b>{/render}</header>{#if open}{@render children()}{/if}{#each xs as x (x)}<li>{#render item(x)}{:else}{/render} {@render row(x)}</li>{/each}<Other>{#render inner()}{:else}{/render}</Other></section>
    ;
    const slots = (try componentSlots(a, panel)).?;
    try std.testing.expectEqual(@as(usize, 4), slots.len);
    try std.testing.expectEqualStrings("header", slots[0].name);
    try std.testing.expect(slots[0].fallback and !slots[0].root and slots[0].params == 0);
    try std.testing.expectEqualStrings("children", slots[1].name);
    try std.testing.expect(slots[1].root and !slots[1].fallback);
    try std.testing.expectEqualStrings("item", slots[2].name);
    try std.testing.expect(!slots[2].root and slots[2].params == 1);
    try std.testing.expectEqualStrings("inner", slots[3].name);
    try std.testing.expect(!slots[3].root);
    try std.testing.expect(try componentSlots(a, "<script lang=\"roc\">\nModel : { n : I64 }\n</script>\n<p>{n}</p>\n") == null);
    const Case = struct { use: []const u8, want: []const u8 };
    const cases = [_]Case{
        .{ .use = "<Panel bind:open={p}><p>a</p></Panel>", .want = "" },
        .{ .use = "<Panel bind:open={p}>{#snippet header()}<i>h</i>{/snippet}{#snippet item(x)}<i>{x}</i>{/snippet}<p>c</p></Panel>", .want = "" },
        .{ .use = "<Panel bind:open={p}></Panel>", .want = "`Panel` renders the slot `children` with no fallback, so a use must give it content: give content between the tags, or write `{#render children()}{:else}...{/render}` in Panel.boink to make the slot optional." },
        .{ .use = "<Panel bind:open={p}>{#snippet footer()}<i>f</i>{/snippet}</Panel>", .want = "`Panel` has no slot `footer` (Panel.boink): the slots of `Panel` are `header`, `children`, `item`, `inner`." },
        .{ .use = "<Panel bind:open={p}>{#snippet header()}<i>a</i>{/snippet}{#snippet header()}<i>b</i>{/snippet}</Panel>", .want = "`header` is given twice to `Panel`: a second `{#snippet header}` at this use. Keep one." },
        .{ .use = "<Panel bind:open={p}><p>a</p>{#snippet children()}<p>b</p>{/snippet}</Panel>", .want = "`children` is given twice to `Panel`: as the content of this use and as a `{#snippet children()}` at this use. Keep one." },
        .{ .use = "<Panel bind:open={p}>{#snippet item()}<i>i</i>{/snippet}</Panel>", .want = "The slot `item` of `Panel` gives 1 argument(s) (Panel.boink), and this snippet takes 0." },
        .{ .use = "<Panel bind:open={p}><p>a</p> <p>b</p></Panel>", .want = "The slot `children` of `Panel` is the root of a block (Panel.boink), so its content is one element or block: it has 2 roots. Wrap them in one element, for example `<div>...</div>`." },
    };
    for (cases) |cs| {
        const src = try std.fmt.allocPrint(a, "<script lang=\"roc\">\nModel : {{ p : Str }}\n</script>\n<main>{s}</main>\n", .{cs.use});
        var d: diagm.Diag = .{ .gpa = a, .file = "T.boink", .src = src };
        var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d };
        const file = try ps.parseFile();
        const uses = try componentsUsed(a, src, file.nodes);
        const found = try checkSlots(a, src, uses[0].el, "Panel", "Panel.boink", slots);
        if (cs.want.len == 0) {
            try std.testing.expectEqual(@as(usize, 0), found.len);
        } else {
            try std.testing.expect(found.len >= 1);
            try std.testing.expectEqualStrings(cs.want, found[0].message);
        }
    }
    // A component with no slots: content is an error.
    const plain = (try componentSlots(a, "<script lang=\"roc\" component>\nBinds : { n : I64 }\n</script>\n<p>{n}</p>\n")).?;
    const src = "<script lang=\"roc\">\nModel : { p : Str }\n</script>\n<main><Tally bind:n={p}>x</Tally></main>\n";
    var d: diagm.Diag = .{ .gpa = a, .file = "T.boink", .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d };
    const file = try ps.parseFile();
    const found = try checkSlots(a, src, (try componentsUsed(a, src, file.nodes))[0].el, "Tally", "Tally.boink", plain);
    try std.testing.expectEqualStrings("`Tally` has no `{@render children()}` (Tally.boink), so a use of it has no content: `Tally` renders no slot.", found[0].message);
}

test "checkFocus: a literal id no element has is an error; blocks, snippets and components count; an open template is not checked" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const diagm = @import("diag.zig");
    const Fake = struct {
        panel: []const u8,
        fn read(p: *anyopaque, name: []const u8) ?[]const u8 {
            const f: *@This() = @ptrCast(@alignCast(p));
            return if (std.mem.eql(u8, name, "Panel")) f.panel else null;
        }
    };
    const Run = struct {
        fn of(al: Allocator, src: []const u8, panel: []const u8) ![]const FocusDiag {
            var d: diagm.Diag = .{ .gpa = al, .file = "T.boink", .src = src };
            var ps: parse.Parser = .{ .src = src, .gpa = al, .diag = &d };
            const file = try ps.parseFile();
            var f: Fake = .{ .panel = panel };
            return checkFocus(al, &schemam.html, src, file, .{ .ctx = &f, .textOf = Fake.read });
        }
    };
    const head = "<script lang=\"roc\">\nModel : { xs : List(U64), on : Bool, id : Str }\n</script>\n";
    const panel = "<script lang=\"roc\" component>\nBinds : { n : I64 }\n</script>\n<input id=\"inner\" />\n";
    const all = head ++
        \\<main><button id="save" onclick={|_, ctx| ctx.focus!("#name")}>s</button>
        \\{#if on}<input id="name" />{:else}<p id="off">x</p>{/if}
        \\{#each xs as x (x)}<li id="row">{x}</li>{/each}{@render s()}<Panel bind:n={on} />
        \\<button onclick={|_, ctx| { ctx.focus!("#row"); ctx.focus_last!("#snip"); Ctx.focus!(ctx, "#inner") }}>f</button>
        \\<button onclick={|_, ctx| { ctx.focus!("#${id}"); ctx.focus!("#a .b"); ctx.focus!("main") }}>g</button></main>
        \\{#snippet s()}<b id="snip">s</b>{/snippet}
    ;
    try std.testing.expectEqual(@as(usize, 0), (try Run.of(a, all, panel)).len);
    const bad = head ++
        \\<main><input id="name" /><button onclick={|_, ctx| { ctx.focus!("#nme"); Ctx.focus!(ctx, "#zzz") }}>f</button><Panel bind:n={on} /></main>
    ;
    const ds = try Run.of(a, bad, panel);
    try std.testing.expectEqual(@as(usize, 2), ds.len);
    try std.testing.expectEqualStrings("\"#nme\"", bad[ds[0].start..ds[0].end]);
    try std.testing.expectEqualStrings("`ctx.focus!(\"#nme\")`: no element has `id=\"nme\"` in this template, its blocks, snippets and components, so the focus would not move. Did you mean `#name`?", ds[0].message);
    try std.testing.expectEqualStrings("`Ctx.focus!(ctx, \"#zzz\")`: no element has `id=\"zzz\"` in this template, its blocks, snippets and components, so the focus would not move. The ids are `#name` and `#inner`.", ds[1].message);
    // Open: a dynamic id, a mixed id, in the template or in a component; a plain view; a
    // component boink cannot read.
    const open_forms = [_]struct { []const u8, []const u8 }{
        .{ "<p id={id}>x</p>", panel },
        .{ "<p id=\"a-{id}\">x</p>", panel },
        .{ "<Panel bind:n={on} />", "<script lang=\"roc\" component>\nBinds : { n : I64 }\n</script>\n<input id={n.to_str()} />\n" },
        .{ "{@render Plain.view at on}", panel },
        .{ "<Other bind:n={on} />", panel },
    };
    for (open_forms) |f| {
        const src = try std.fmt.allocPrint(a, "{s}<main>{s}<button onclick={{|_, ctx| ctx.focus!(\"#nope\")}}>f</button></main>\n", .{ head, f[0] });
        try std.testing.expectEqual(@as(usize, 0), (try Run.of(a, src, f[1])).len);
    }
    // A component template is open: its focus call may name an id of the page that uses it.
    const comp = "<script lang=\"roc\" component>\nBinds : { n : I64 }\n</script>\n<p id=\"a\"><button onclick={|_, ctx| ctx.focus!(\"#page-field\")}>f</button></p>\n";
    try std.testing.expectEqual(@as(usize, 0), (try Run.of(a, comp, panel)).len);
    // The same template, closed: the error.
    const closed = head ++ "<main><p id=\"a\">x</p><button onclick={|_, ctx| ctx.focus!(\"#nope\")}>f</button></main>\n";
    try std.testing.expectEqual(@as(usize, 1), (try Run.of(a, closed, panel)).len);
    try std.testing.expectEqualStrings("`ctx.focus!(\"#nope\")`: no element has `id=\"nope\"` in this template, its blocks, snippets and components, so the focus would not move. The ids are `#a`.", (try Run.of(a, closed, panel))[0].message);
}

test "componentSlots: a call of a script definition, an import, a prop, a bind or a template name is a value, not a slot (docs/RENDER_VALUE_DESIGN.md 3.2 step 2)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\<script lang="roc" component>
        \\import Fmt exposing [fmt]
        \\import "a.txt" as txt : Str
        \\Binds : { xs : List(I64) }
        \\Props : { p : I64 -> View({}) }
        \\
        \\show : I64 -> View({})
        \\show = |x| View.text("")
        \\</script>
        \\<ul>{@render show(1)}{@render fmt(1)}{@render txt(1)}{@render p(1)}{@render xs(1)}{#each xs as f (f)}{@render f(1)}{@render row(f)}{/each}{@const g = show}{@render g(1)}{@render children()}</ul>
        \\
    ;
    const slots = (try componentSlots(a, src)).?;
    try std.testing.expectEqual(@as(usize, 2), slots.len);
    try std.testing.expectEqualStrings("row", slots[0].name);
    try std.testing.expectEqualStrings("children", slots[1].name);
}
