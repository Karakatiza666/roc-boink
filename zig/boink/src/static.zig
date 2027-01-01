//! E4: which content of an app's templates is the same in the exported HTML file and in every
//! browser at that URL, whatever the user does (docs/design/static-export-design.md 4.3, 7.2).
//! Such content is in the file already, so the wasm needs only the empty element.
//!
//! One pass over the parsed templates of the whole app, after the plugins and before gen. It
//! starts with everything static and walks from the layouts and pages (or the one template of
//! `app.roc`) down through what stays in the wasm. A live argument, or a place inside a block on
//! state, marks that prop or component as live. It repeats until nothing changes: every mark goes
//! from static to live only, so it ends.
//!
//! No types: a Roc function whose name has no `!` is pure, so the free names of an expression
//! decide. **When the pass does not know, the answer is live**: that costs bytes, a wrong `static`
//! shows old content. The rules of 4.3 are named R1 to R8 below.

const std = @import("std");
const Allocator = std.mem.Allocator;
const eql = std.mem.eql;
const lex = @import("lex.zig");
const parse = @import("parse.zig");
const gen = @import("gen.zig");
const scopem = @import("scope.zig");
const schemam = @import("schema.zig");
const contentm = @import("content.zig");
const loadsm = @import("loads.zig");
const diagm = @import("diag.zig");
const importsm = @import("imports.zig");
const srcmap = @import("srcmap.zig");

/// R8: less content than this, with no hole or block in it, stays in the wasm: a mark costs as
/// much. A hole is code, and what it reads can be large (a list of all documents).
pub const min_bytes = 64;

// ---- what goes in ----

/// A template of the app: a `.boink` file, a route file, or what a plugin made.
pub const Source = struct {
    /// As `boink explain` names it: `Docs.boink`, `routes/docs/[slug]/Page.boink`.
    file: []const u8,
    /// `Docs`, `RoutesDocsSlugPage`.
    module: []const u8,
    /// Its key (imports.zig). When it is "", the file is beside `app.roc` and the key is `module`.
    key: []const u8 = "",
    /// The text that gen compiles. Every offset of the result is in it.
    src: []const u8,
    /// A page or a layout: what the route scan gives gen. `file` is then its path from the app.
    route: ?gen.Route = null,
    /// A plugin made `src`: its map, so a place is told in the plugin's source (`Intro.md`).
    map: ?*const srcmap.Map = null,
    /// The same map with the plugin's source, for a message, and the name of `src` in it.
    up: ?diagm.Diag.Upstream = null,
    path: []const u8 = "",

    pub fn keyOf(s: Source) []const u8 {
        return if (s.key.len > 0) s.key else s.module;
    }
};

pub const App = struct {
    schema: *const schemam.Schema = &schemam.html,
    files: []const Source,
    /// The text of `app.roc`: it names the root template.
    app_roc: []const u8,
    /// The texts of the other `.roc` modules of the app: a template whose `view` one of them
    /// uses is shown where this pass cannot see.
    modules: []const []const u8 = &.{},
    /// The browser shows the not-found page for each URL that gets `404.html`, also when the
    /// router's own patterns match the URL (`/docs/typo` with `docs/[slug]`). Then R5 holds for
    /// `route == X(..)` too. Without it only for an `X` with no parameters.
    not_found_pinned: bool = false,
};

// ---- what comes out ----

/// Why something is live, and where: a file of `App.files` and an offset of its `src`.
pub const Reason = struct { file: u32, pos: u32, text: []const u8 };

/// An element with content that the walk met, in source order.
pub const Part = struct {
    /// The offset of its `<` (`parse.Element.open`); 0 for the row of a whole file (`tag` "").
    open: u32,
    tag: []const u8,
    /// About how many bytes its content takes in the wasm (text and tags; a hole 16, a block 40).
    bytes: usize = 0,
    /// Null: static, the browser's version of the element has no children. Else why it is live.
    why: ?Reason = null,
};

/// Neighbouring cases of a `{#match}` that are one case in the browser's version (7.2): each
/// body is one component whose root is a static `<tag>` with no attributes.
pub const Merge = gen.Static.Merge;

pub const FileResult = struct {
    /// False: no live part of the app uses the template, so nothing of it is in the wasm.
    in_wasm: bool,
    /// The browser's version of the module needs no content: only static content uses the template, and
    /// no Roc code names its `view` or `ops`.
    gone: bool = false,
    /// The whole file is live for this one reason (R3, R4); `parts` has that one row.
    whole: ?Reason,
    parts: []const Part,
    /// Cases `from..to` (`to` not included) of the match at `match`.
    merges: []const Merge,
    /// The bytes of its own text and tags (`Pass.ownText`), and those of them in the wasm.
    text: usize = 0,
    in_text: usize = 0,

    /// What gen leaves out of the browser's version (E6).
    pub fn forGen(r: FileResult, a: Allocator, titles: bool) E!gen.Static {
        var parts: std.ArrayList(u32) = .empty;
        for (r.parts) |p| if (r.isStatic(p.open)) try parts.append(a, p.open);
        return .{ .parts = parts.items, .merges = r.merges, .titles = titles, .gone = r.gone };
    }

    /// The browser's version of the element at `open` has no children.
    pub fn isStatic(r: FileResult, open: u32) bool {
        for (r.parts) |p| if (p.open == open and p.tag.len > 0 and p.why == null and !eql(u8, p.tag, title_tag)) return true;
        return false;
    }
};

pub const Result = struct {
    /// One for each of `App.files`, in its order.
    files: []const FileResult,
    /// Null: every title of the app is static, so none is in the wasm. Else all stay.
    titles: ?Reason,
    /// The `<script>` elements in static content, for the warning STATIC SCRIPT.
    scripts: []const At,
    rounds: u32,
};

pub const At = struct { file: u32, pos: u32 };

// ---- the pass ----

const E = Allocator.Error;
const title_tag = "boink:title";
const head_tag = "boink:head";

const Name = struct {
    name: []const u8,
    /// A state name: what it is. The reason is told where an expression reads it.
    state: []const u8 = "",
    /// A prop, or a name of a block: why its value is live, at the place it comes from.
    why: ?Reason = null,
    /// `route` in a layout above the not-found page (R5).
    unknown_route: bool = false,

    fn live(n: Name) bool {
        return n.state.len > 0 or n.why != null;
    }
};

const Env = struct {
    names: []const Name,
    /// Why the content between the tags of this use is live (`{@render children()}`).
    slot: ?Reason = null,

    fn get(e: Env, name: []const u8) ?Name {
        var i = e.names.len;
        while (i > 0) {
            i -= 1;
            if (eql(u8, e.names[i].name, name)) return e.names[i];
        }
        return null;
    }
};

/// What an element does to the open nesting rules: the ones it lets through, the ones it opens.
const Through = struct {
    keep: u64 = std.math.maxInt(u64),
    add: u64 = 0,

    fn of(t: Through, open: u64) u64 {
        return open & t.keep | t.add;
    }
};

const Role = enum { app, component, page, layout };

const File = struct {
    id: u32,
    in: Source,
    role: Role,
    /// Does not parse: gen says why. Every part of it is unknown.
    broken: bool = false,
    nodes: []const parse.Node = &.{},
    /// Its state, and the definitions of its script that read state.
    state: []const Name = &.{},
    props: []const []const u8 = &.{},
    /// The names of the script and its imports whose value is the same everywhere (R1).
    defs: []const []const u8 = &.{},
    /// The modules that the imports of the script name.
    binds: []const importsm.Binding = &.{},
    /// The places where the browser's HTML parser makes another tree than the template.
    moved: []const u32 = &.{},
    has_pages: bool = false,
    has_guard: bool = false,
    not_found: bool = false,
    /// A layout above the not-found page, or the root layout.
    unknown_route: bool = false,
    /// Why no HTML file has it whole (R4), or why it is shown out of sight.
    out: ?Reason = null,
    /// The nearest layout above a route file.
    parent: ?*File = null,

    // The meet over the uses that stay in the wasm (R7).
    used: bool = false,
    place: ?Reason = null,
    prop_why: []?Reason = &.{},
    slot_why: ?Reason = null,
    /// The place of what it renders between its tags (`children()`), and of a layout's pages.
    slot_place: ?Reason = null,

    /// The nesting rules (bits, `Pass.chain`) open around every use, and around `children()` in it.
    above: u64 = 0,
    slot_above: u64 = 0,
    /// The rules that its elements break in such a place; what `children()` does to the open rules.
    deep: ?u64 = null,
    slot_pass: ?Through = null,

    /// `useWhy` with static props and content, in this round.
    memo: ?struct { why: ?Reason } = null,
    size: ?usize = null,
    holes: ?bool = null,

    parts: std.ArrayList(Part) = .empty,
    merges: std.ArrayList(Merge) = .empty,
    /// The components of each of `merges`.
    merged: std.ArrayList([]const *File) = .empty,
    /// `scriptsIn` read it.
    scripted: bool = false,
};

/// These look at their children when they mount (R6), so neither they nor what is in them can
/// be filled later. A custom element (a name with a hyphen) too.
const readers = [_][]const u8{ "select", "textarea", "datalist", "optgroup", "option", "object" };
/// These are never the empty element themselves: a form control (R6), or an element whose content
/// the browser does not keep as its children, or runs.
const unmarked = [_][]const u8{ "button", "input", "output", "meter", "progress", "script", "template", "noscript", "iframe", "noembed", "noframes", "xmp", "plaintext" };
/// Attributes that the runtime sets as DOM properties and that an HTML file cannot say.
const properties = [_][]const u8{ "indeterminate", "selectedIndex", "scrollTop", "scrollLeft", "muted" };

fn inList(list: []const []const u8, s: []const u8) bool {
    for (list) |x| if (eql(u8, x, s)) return true;
    return false;
}

const Pass = struct {
    a: Allocator,
    app: App,
    files: []File,
    changed: bool = false,
    final: bool = false,
    titles: ?Reason = null,
    scripts: std.ArrayList(At) = .empty,
    /// The nesting rules of the browser's HTML parser (`Content.nesting`, a bit each) that an
    /// element around has open: a `<p>` that a `<div>` here would end. content.zig checks one
    /// file and the roots of the components in it; this crosses files. In the exported file such
    /// an element loses its content to the element around it.
    chain: u64 = 0,
    /// The walk of a layout that is live as a whole (`File.out`): that says nothing about the
    /// pages below it, which have HTML files of their own.
    shell: bool = false,
    /// The components whose content is being read, outermost first.
    stack: std.ArrayList(*File) = .empty,

    fn why(p: *Pass, f: *const File, pos: u32, comptime fmt: []const u8, args: anytype) E!?Reason {
        return .{ .file = f.id, .pos = pos, .text = try std.fmt.allocPrint(p.a, fmt, args) };
    }

    fn byKey(p: *Pass, key: []const u8) ?*File {
        for (p.files) |*f| if (eql(u8, f.in.keyOf(), key)) return f;
        return null;
    }

    /// The key of the file `name` beside `f`.
    fn beside(p: *Pass, f: *const File, name: []const u8) ?[]const u8 {
        for (p.files) |x| {
            const key = x.in.keyOf();
            if (eql(u8, importsm.lastPart(key), name) and eql(u8, importsm.dirOf(key), importsm.dirOf(f.in.keyOf()))) return key;
        }
        return null;
    }

    /// The template of the tag `<Foo>` in `f`; null: not one this pass can read.
    fn comp(p: *Pass, f: *const File, tag: []const u8) ?*File {
        const key = if (importsm.find(f.binds, tag)) |b| b.key else p.beside(f, tag);
        const c = p.byKey(key orelse return null) orelse return null;
        return if (c.role == .component and !c.broken) c else null;
    }

    // ---- the parser's nesting, across files ----

    fn rules(p: *Pass) []const schemam.Nesting {
        const c = p.app.schema.content orelse return &.{};
        return c.nesting[0..@min(c.nesting.len, 64)];
    }

    fn through(p: *Pass, tag: []const u8) Through {
        var t: Through = .{};
        for (p.rules(), 0..) |r, i| {
            const bit = @as(u64, 1) << @intCast(i);
            if (inList(r.in, tag)) {
                t.add |= bit;
            } else if (r.direct or inList(r.stop, tag) or (r.stop_at_tags and inList(r.tags, tag)) or
                (r.stop_special and inList(p.app.schema.content.?.special, tag) and !inList(r.pass, tag))) t.keep &= ~bit;
        }
        return t;
    }

    /// The rules that `<tag>` breaks where they are open.
    fn breaks(p: *Pass, tag: []const u8) u64 {
        var b: u64 = 0;
        for (p.rules(), 0..) |r, i| if (inList(r.tags, tag)) {
            b |= @as(u64, 1) << @intCast(i);
        };
        return b;
    }

    /// `breaks` of the whole content of the component `c`, less what its own elements stop.
    fn deepOf(p: *Pass, c: *File) u64 {
        if (c.deep == null) {
            c.deep = 0;
            c.deep = p.deepIn(c, c.nodes);
        }
        return c.deep.?;
    }

    fn deepIn(p: *Pass, f: *const File, ns: []const parse.Node) u64 {
        var b: u64 = 0;
        for (ns) |n| switch (n) {
            .element => |el| {
                const tag = el.tag.text(f.in.src);
                const kids = p.deepIn(f, el.kids);
                if (scopem.isComponentTag(tag)) {
                    if (p.comp(f, tag)) |c| b |= p.deepOf(c);
                    b |= kids;
                } else b |= p.breaks(tag) | kids & p.through(tag).keep;
            },
            .if_ => |x| {
                for (x.arms) |arm| b |= p.deepIn(f, arm.body);
                if (x.else_) |e| b |= p.deepIn(f, e);
            },
            .each => |x| {
                b |= p.deepIn(f, x.body);
                if (x.else_) |e| b |= p.deepIn(f, e);
            },
            .key => |x| b |= p.deepIn(f, x.body),
            .match_ => |x| for (x.cases) |c| {
                b |= p.deepIn(f, c.body);
            },
            .snippet => |x| b |= p.deepIn(f, x.body),
            .render => |x| if (x.fallback) |fb| {
                b |= p.deepIn(f, fb);
            },
            .await_ => |x| {
                b |= p.deepIn(f, x.pending);
                for ([_]?parse.AwaitPart{ x.then_, x.catch_ }) |part| if (part) |t| {
                    b |= p.deepIn(f, t.body);
                };
            },
            .text, .expr, .const_ => {},
        };
        return b;
    }

    /// What the elements of `c` around its `{@render children()}` do to the open rules.
    fn slotPass(p: *Pass, c: *File) Through {
        if (c.slot_pass == null) {
            c.slot_pass = .{};
            var t: Through = .{ .keep = 0 };
            p.slotsIn(c, c.nodes, .{}, &t);
            c.slot_pass = t;
        }
        return c.slot_pass.?;
    }

    fn slotsIn(p: *Pass, f: *const File, ns: []const parse.Node, at: Through, out: *Through) void {
        for (ns) |n| switch (n) {
            .element => |el| {
                const tag = el.tag.text(f.in.src);
                const t: Through = if (!scopem.isComponentTag(tag)) p.through(tag) else if (p.comp(f, tag)) |c| p.slotPass(c) else .{};
                p.slotsIn(f, el.kids, .{ .keep = at.keep & t.keep, .add = t.of(at.add) }, out);
            },
            .if_ => |x| {
                for (x.arms) |arm| p.slotsIn(f, arm.body, at, out);
                if (x.else_) |e| p.slotsIn(f, e, at, out);
            },
            .each => |x| {
                p.slotsIn(f, x.body, at, out);
                if (x.else_) |e| p.slotsIn(f, e, at, out);
            },
            .key => |x| p.slotsIn(f, x.body, at, out),
            .match_ => |x| for (x.cases) |c| p.slotsIn(f, c.body, at, out),
            .snippet => |x| p.slotsIn(f, x.body, at, out),
            .await_ => |x| {
                p.slotsIn(f, x.pending, at, out);
                for ([_]?parse.AwaitPart{ x.then_, x.catch_ }) |part| if (part) |t| p.slotsIn(f, t.body, at, out);
            },
            .render => |x| {
                out.keep |= at.keep;
                out.add |= at.add;
                if (x.fallback) |b| p.slotsIn(f, b, at, out);
            },
            .text, .expr, .const_ => {},
        };
    }

    fn nested(p: *Pass, f: *const File, at: u32, tag: []const u8, b: u64) E!?Reason {
        if (p.chain & b == 0) return null;
        return p.why(f, at, "the browser's HTML parser does not keep `<{s}>` inside the elements around it", .{tag});
    }

    // ---- is it static? ----

    /// R1: why the value of `e` is not the same everywhere.
    fn expr(p: *Pass, f: *const File, e: parse.Expr, env: Env) E!?Reason {
        const src = f.in.src;
        for (e.toks) |t| if (t.effect) return p.why(f, t.start, "`{s}` has an effect", .{src[t.start..t.end]});
        const uses = lex.freeUses(p.a, src, e.toks) catch return p.why(f, e.span.start, "an expression that boink cannot read", .{});
        for (uses) |u| {
            if (env.get(u.name)) |n| {
                if (n.live() and !p.exempt(f, e.toks, tokAt(e.toks, u.start), n)) return p.liveName(f, n, u.start);
            } else if (!inList(f.defs, u.name)) return p.why(f, u.start, "boink does not know `{s}`", .{u.name});
        }
        // The scan above can miss a use after a lambda or a `match` arm of the same name. So any
        // mention of a live name counts, also of a lambda parameter with that name.
        for (e.toks, 0..) |t, i| {
            if (t.kind != .lower or lex.isKeyword(src[t.start..t.end])) continue;
            if (i > 0 and e.toks[i - 1].kind == .dot) continue;
            if (i + 1 < e.toks.len and e.toks[i + 1].kind == .colon) continue;
            const n = env.get(src[t.start..t.end]) orelse continue;
            if (n.live() and !p.exempt(f, e.toks, i, n)) return p.liveName(f, n, t.start);
        }
        return null;
    }

    fn liveName(p: *Pass, f: *const File, n: Name, at: u32) E!?Reason {
        return n.why orelse try p.why(f, at, "`{s}` is {s}", .{ n.name, n.state });
    }

    fn tokAt(toks: []const lex.Tok, start: u32) usize {
        for (toks, 0..) |t, i| if (t.start == start) return i;
        return toks.len;
    }

    /// R5: `route == X` (or `!=`, or the sides swapped) at the use `toks[i]` of `route` in a
    /// layout above the not-found page: `X` is the route of a page with a file of its own, so no
    /// URL that gets `404.html` is `X`.
    fn exempt(p: *Pass, f: *const File, toks: []const lex.Tok, i: usize, n: Name) bool {
        if (!n.unknown_route or i >= toks.len) return false;
        const src = f.in.src;
        const T = struct {
            fn cmp(s: []const u8, ts: []const lex.Tok, k: usize) bool {
                if (k >= ts.len or ts[k].kind != .op) return false;
                const x = s[ts[k].start..ts[k].end];
                return eql(u8, x, "==") or eql(u8, x, "!=");
            }
            fn ends(ts: []const lex.Tok, k: usize) bool {
                return k >= ts.len or (ts[k].kind != .dot and ts[k].kind != .lparen);
            }
        };
        if (T.cmp(src, toks, i + 1)) {
            var j = i + 2;
            if (j + 2 < toks.len and toks[j].kind == .upper and eql(u8, src[toks[j].start..toks[j].end], "Route") and toks[j + 1].kind == .dot) j += 2;
            if (j >= toks.len or toks[j].kind != .upper) return false;
            const tag = src[toks[j].start..toks[j].end];
            if (j + 1 < toks.len and toks[j + 1].kind == .lparen) {
                const close = lex.matching(toks, j + 1) orelse return false;
                return p.app.not_found_pinned and !p.notFoundTag(tag) and T.ends(toks, close + 1);
            }
            return !p.notFoundTag(tag) and T.ends(toks, j + 1);
        }
        if (i < 2 or !T.cmp(src, toks, i - 1) or toks[i - 2].kind != .upper or !T.ends(toks, i + 1)) return false;
        if (i > 2 and toks[i - 3].kind == .dot) {
            if (i < 4 or !eql(u8, src[toks[i - 4].start..toks[i - 4].end], "Route")) return false;
            if (i > 4 and toks[i - 5].kind == .dot) return false;
        }
        return !p.notFoundTag(src[toks[i - 2].start..toks[i - 2].end]);
    }

    /// The route of the not-found page itself (`Path`), or of no page (`NotFound`).
    fn notFoundTag(p: *Pass, tag: []const u8) bool {
        if (eql(u8, tag, "NotFound")) return true;
        for (p.files) |*f| if (f.not_found and std.mem.indexOf(u8, f.in.module, tag) != null) return true;
        return false;
    }

    fn value(p: *Pass, f: *const File, v: parse.Value, env: Env) E!?Reason {
        switch (v) {
            .none, .text => {},
            .expr => |e| return p.expr(f, e, env),
            .mixed => |ps| for (ps) |x| if (x == .expr) if (try p.expr(f, x.expr, env)) |w| return w,
        }
        return null;
    }

    fn with(p: *Pass, env: Env, more: []const Name) E!Env {
        var o = env;
        o.names = try std.mem.concat(p.a, Name, &.{ env.names, more });
        return o;
    }

    fn bind(p: *Pass, f: *const File, env: Env, pat: parse.Expr, w: ?Reason) E!Env {
        var o: std.ArrayList(Name) = .empty;
        for (try lex.patternBinders(p.a, f.in.src, pat.toks)) |u| try o.append(p.a, .{ .name = u.name, .why = w });
        return p.with(env, o.items);
    }

    fn eachEnv(p: *Pass, f: *const File, x: parse.Each, env: Env, w: ?Reason) E!Env {
        var o = if (x.pat) |pt| try p.bind(f, env, pt, w) else try p.with(env, &.{.{ .name = x.item.text(f.in.src), .why = w }});
        if (x.index) |ix| o = try p.with(o, &.{.{ .name = ix.text(f.in.src), .why = w }});
        return o;
    }

    /// `env` after the node `n`: a `{@const}` or the state of a `{@load}` binds in its block.
    fn after(p: *Pass, f: *const File, n: parse.Node, env: Env) E!Env {
        switch (n) {
            .const_ => |c| return p.with(env, &.{.{ .name = c.name.text(f.in.src), .why = try p.expr(f, c.e, env) }}),
            .element => |el| if (el.load) |l| {
                const t = l.e.toks;
                if (t.len > 2 and t[0].kind == .lower and t[1].kind == .eq) return p.with(env, &.{.{ .name = f.in.src[t[0].start..t[0].end], .state = "a load" }});
            },
            else => {},
        }
        return env;
    }

    /// Why the nodes, with all below them, are not the same everywhere (R1, R2).
    fn seq(p: *Pass, f: *const File, ns: []const parse.Node, env0: Env) E!?Reason {
        var env = env0;
        for (ns) |n| {
            if (try p.node(f, n, env)) |w| return w;
            env = try p.after(f, n, env);
        }
        return null;
    }

    fn movedAt(p: *Pass, f: *const File, from: u32, to: u32) E!?Reason {
        for (f.moved) |m| if (m >= from and m < to) return p.why(f, m, "the browser's HTML parser moves or changes it", .{});
        return null;
    }

    fn node(p: *Pass, f: *const File, n: parse.Node, env: Env) E!?Reason {
        const src = f.in.src;
        switch (n) {
            .text => |t| return p.movedAt(f, t.start, t.end),
            .expr => |e| return try p.movedAt(f, e.span.start -| 1, e.span.end + 1) orelse p.expr(f, e, env),
            .const_ => |c| return p.expr(f, c.e, env),
            .element => |el| {
                const tag = el.tag.text(src);
                if (el.load != null) return p.why(f, el.open, "a load", .{});
                if (try p.movedAt(f, el.open, el.tag.end)) |w| return w;
                if (eql(u8, tag, head_tag)) return null; // never in the wasm
                if (eql(u8, tag, title_tag)) return p.titles orelse p.seq(f, el.kids, env);
                if (std.mem.startsWith(u8, tag, "boink:")) return p.why(f, el.open, "`<{s}>` runs in the browser", .{tag});
                if (scopem.isComponentTag(tag)) {
                    for (el.attrs) |at| if (at.form != .plain) return p.why(f, at.name.start, "`{s}` on `<{s}>`", .{ at.name.text(src), tag });
                    const c = p.comp(f, tag) orelse return p.why(f, el.open, "`<{s}>` is not a component of this app", .{tag});
                    if (try p.nested(f, el.open, tag, p.deepOf(c))) |w| return w;
                    return p.useWhy(c, try p.useEnv(f, el, c, env), f, el.open);
                }
                if (try p.nested(f, el.open, tag, p.breaks(tag))) |w| return w;
                const outer = p.chain;
                defer p.chain = outer;
                p.chain = p.through(tag).of(outer);
                return try p.attrs(f, el, env) orelse p.seq(f, el.kids, env);
            },
            .if_ => |x| {
                if (try p.movedAt(f, x.open, x.open + 1)) |w| return w;
                for (x.arms) |arm| {
                    if (try p.expr(f, arm.cond, env)) |w| return w;
                    if (try p.seq(f, arm.body, env)) |w| return w;
                }
                return if (x.else_) |e| p.seq(f, e, env) else null;
            },
            .each => |x| {
                if (try p.movedAt(f, x.open, x.open + 1)) |w| return w;
                if (try p.eachWhy(f, x, env)) |w| return w;
                if (try p.seq(f, x.body, try p.eachEnv(f, x, env, null))) |w| return w;
                return if (x.else_) |e| p.seq(f, e, env) else null;
            },
            .key => |x| {
                if (try p.movedAt(f, x.open, x.open + 1)) |w| return w;
                if (try p.expr(f, x.e, env)) |w| return w;
                return p.seq(f, x.body, if (x.as_) |s| try p.with(env, &.{.{ .name = s.text(src) }}) else env);
            },
            .match_ => |x| {
                if (try p.movedAt(f, x.open, x.open + 1)) |w| return w;
                if (try p.matchWhy(f, x, env)) |w| return w;
                for (x.cases) |c| if (try p.seq(f, c.body, try p.bind(f, env, c.pat, null))) |w| return w;
                return null;
            },
            // Its definition is needed where it is rendered.
            .snippet => |x| return p.why(f, x.open, "a snippet", .{}),
            .render => |x| {
                if (p.isSlot(f, x, env) and x.fallback == null) return if (f.role == .layout) p.why(f, x.open, "the pages below the layout", .{}) else env.slot;
                return p.why(f, x.open, "a snippet, a slot with a name or a fallback, or a rendered value", .{});
            },
            .await_ => |x| return p.why(f, x.open, "`{{#await}}`", .{}),
        }
    }

    /// The items of an each that is not the same list with the same keys everywhere.
    fn eachWhy(p: *Pass, f: *const File, x: parse.Each, env: Env) E!?Reason {
        if (x.lazy != null or x.onrange != null) return p.why(f, x.open, "a lazy list", .{});
        if (x.select != null) return p.why(f, x.open, "a list with `select=`", .{});
        if (try p.expr(f, x.src, env)) |w| return w;
        return if (x.key) |k| p.expr(f, k, try p.eachEnv(f, x, env, null)) else null;
    }

    fn matchWhy(p: *Pass, f: *const File, x: parse.Match, env: Env) E!?Reason {
        if (x.load != null) return p.why(f, x.open, "a load", .{});
        if (try p.expr(f, x.e, env)) |w| return w;
        for (x.cases) |c| if (c.guard) |g| if (try p.expr(f, g, try p.bind(f, env, c.pat, null))) |w| return w;
        return null;
    }

    /// `{@render children()}`: the content between the tags of the use.
    fn isSlot(p: *Pass, f: *const File, x: parse.Render, env: Env) bool {
        const c = scopem.callOf(f.in.src, x.e) orelse return false;
        if (!eql(u8, c.name, scopem.default_slot) or c.args > 0 or x.key != null) return false;
        if (f.role != .component and f.role != .layout) return false;
        // A value or a snippet of that name.
        if (env.get(c.name) != null or inList(f.defs, c.name)) return false;
        var names: std.ArrayList([]const u8) = .empty;
        scopem.snippetNames(p.a, f.in.src, f.nodes, &names) catch return false;
        return !inList(names.items, c.name);
    }

    /// R2, R6: what an element itself adds to the content it is in.
    fn attrs(p: *Pass, f: *const File, el: parse.Element, env: Env) E!?Reason {
        const src = f.in.src;
        const tag = el.tag.text(src);
        for (el.attrs) |at| {
            const name = at.name.text(src);
            switch (gen.kindOf(p.app.schema, at)) {
                .on => return p.why(f, at.name.start, "the handler `{s}`", .{name}),
                .bind, .static => return p.why(f, at.name.start, "`{s}`", .{name}),
                .hole, .plain => {},
            }
            if (inList(&properties, name) or (eql(u8, name, "value") and inList(&readers, tag) and !eql(u8, tag, "option")))
                return p.why(f, at.name.start, "`{s}` of `<{s}>` is set by the runtime, not by the HTML", .{ name, tag });
            if (try p.value(f, at.value, env)) |w| return w;
        }
        return null;
    }

    /// The names in the component `c` at the use `el` of `f`.
    fn useEnv(p: *Pass, f: *const File, el: parse.Element, c: *File, env: Env) E!Env {
        var ns: std.ArrayList(Name) = .empty;
        try ns.appendSlice(p.a, c.state);
        for (c.props) |pr| {
            var w: ?Reason = null;
            var given = false;
            for (el.attrs) |at| if (at.form == .plain and eql(u8, at.name.text(f.in.src), pr)) {
                given = true;
                w = w orelse try p.value(f, at.value, env);
            };
            if (!given) w = try p.why(f, el.open, "the prop `{s}` has no value here", .{pr});
            try ns.append(p.a, .{ .name = pr, .why = w });
        }
        const outer = p.chain;
        defer p.chain = outer;
        p.chain = p.slotPass(c).of(outer);
        return .{ .names = ns.items, .slot = try p.slotWhy(f, el.kids, env) };
    }

    /// The content between the tags of a use, less its `{#snippet}`s (slots with a name).
    fn slotWhy(p: *Pass, f: *const File, kids: []const parse.Node, env0: Env) E!?Reason {
        var env = env0;
        for (kids) |n| {
            if (n == .snippet) continue;
            if (try p.node(f, n, env)) |w| return w;
            env = try p.after(f, n, env);
        }
        return null;
    }

    /// R7: the content of the component `c` with the props of one use.
    fn useWhy(p: *Pass, c: *File, env: Env, f: *const File, at: u32) E!?Reason {
        for (p.stack.items) |x| if (x == c) return p.why(f, at, "`<{s}>` uses itself", .{c.in.module});
        // Snippets at the use fill slots with names, which are live where `c` renders them.
        const plain = env.slot == null and for (env.names[c.state.len..]) |n| {
            if (n.live()) break false;
        } else true;
        if (plain) if (c.memo) |m| return m.why;
        const outer = p.stack.items.len;
        try p.stack.append(p.a, c);
        const w = try p.seq(c, c.nodes, env);
        _ = p.stack.pop();
        // A reason of a component further out (a cycle) is not `c`'s own.
        if (plain and (w == null or outer == 0)) c.memo = .{ .why = w };
        return w;
    }

    // ---- the walk through what stays in the wasm ----

    fn meet(p: *Pass, x: *?Reason, w: ?Reason) void {
        if (x.* == null and w != null) {
            x.* = w;
            p.changed = true;
        }
    }

    fn open(p: *Pass, x: *u64, bits: u64) void {
        if (x.* | bits == x.*) return;
        x.* |= bits;
        p.changed = true;
    }

    fn inBlock(p: *Pass, f: *const File, at: u32, what: []const u8, w: ?Reason) E!?Reason {
        const r = w orelse return null;
        return p.why(f, at, "it is in `{s}`: {s}", .{ what, r.text });
    }

    fn titleLive(p: *Pass, w: Reason) void {
        if (p.titles == null) {
            p.titles = w;
            p.changed = true;
        }
    }

    fn row(p: *Pass, f: *File, el: parse.Element, bytes: usize, w: ?Reason) E!void {
        if (p.final) try f.parts.append(p.a, .{ .open = el.open, .tag = el.tag.text(f.in.src), .bytes = bytes, .why = w });
    }

    /// `place` (R3): why the nodes may not be in the HTML as the browser has them; null: they are.
    /// `quiet`: an element around them has the row that says why.
    fn walk(p: *Pass, f: *File, ns: []const parse.Node, env0: Env, place: ?Reason, quiet: bool) E!void {
        const src = f.in.src;
        var env = env0;
        for (ns) |n| {
            switch (n) {
                .text, .expr, .const_ => {},
                .element => |el| try p.walkElement(f, el, env, place, quiet),
                .if_ => |x| {
                    var w: ?Reason = null;
                    for (x.arms) |arm| w = w orelse try p.expr(f, arm.cond, env);
                    const pl = place orelse try p.inBlock(f, x.open, try p.cut("{#if ", x.arms[0].cond.span.text(src)), w);
                    for (x.arms) |arm| try p.walk(f, arm.body, env, pl, quiet);
                    if (x.else_) |e| try p.walk(f, e, env, pl, quiet);
                },
                .each => |x| {
                    const w = try p.eachWhy(f, x, env);
                    const pl = place orelse try p.inBlock(f, x.open, try p.cut("{#each ", x.src.span.text(src)), w);
                    try p.walk(f, x.body, try p.eachEnv(f, x, env, w), pl, quiet);
                    if (x.else_) |e| try p.walk(f, e, env, pl, quiet);
                },
                .key => |x| {
                    const w = try p.expr(f, x.e, env);
                    const pl = place orelse try p.inBlock(f, x.open, try p.cut("{#key ", x.e.span.text(src)), w);
                    try p.walk(f, x.body, if (x.as_) |s| try p.with(env, &.{.{ .name = s.text(src), .why = w }}) else env, pl, quiet);
                },
                .match_ => |x| {
                    const w = try p.matchWhy(f, x, env);
                    const pl = place orelse try p.inBlock(f, x.open, try p.cut("{#match ", x.e.span.text(src)), w);
                    for (x.cases) |c| try p.walk(f, c.body, try p.bind(f, env, c.pat, w), pl, quiet);
                    if (p.final and pl == null) try p.mergeCases(f, x);
                },
                .await_ => |x| {
                    const w = try p.why(f, x.open, "it is in `{{#await}}`", .{});
                    const pl = place orelse w;
                    try p.walk(f, x.pending, env, pl, quiet);
                    for ([_]?parse.AwaitPart{ x.then_, x.catch_ }) |part| if (part) |t|
                        try p.walk(f, t.body, if (t.name) |s| try p.with(env, &.{.{ .name = s.text(src), .why = w }}) else env, pl, quiet);
                },
                // Its body sees its parameters and the names of the file.
                .snippet => |x| try p.walkSnippet(f, x, .{ .names = (try p.rootEnv(f)).names }, place, quiet),
                .render => |x| {
                    if (p.isSlot(f, x, env)) {
                        if (!p.shell) p.meet(&f.slot_place, place);
                        p.open(&f.slot_above, p.chain);
                    } else {
                        // A view that this pass cannot read can have a title.
                        const c = scopem.callOf(src, x.e);
                        if (c == null or env.get(c.?.name) != null or inList(f.defs, c.?.name))
                            p.titleLive((try p.why(f, x.open, "a rendered value can have a title", .{})).?);
                        if (c != null and eql(u8, c.?.name, scopem.default_slot)) p.meet(&f.slot_place, try p.why(f, x.open, "it is in a slot with arguments", .{}));
                    }
                    if (x.fallback) |b| try p.walk(f, b, env, place orelse try p.why(f, x.open, "it is in `{{#render}}`", .{}), quiet);
                },
            }
            env = try p.after(f, n, env);
        }
    }

    /// `{#if open}` of a block's head, cut to one short line.
    fn cut(p: *Pass, head: []const u8, text: []const u8) E![]const u8 {
        const t = std.mem.trim(u8, text, " \t\r\n");
        const nl = std.mem.indexOfScalar(u8, t, '\n') orelse t.len;
        var end = @min(nl, 40);
        while (end > 0 and end < t.len and t[end] & 0xc0 == 0x80) end -= 1;
        return std.fmt.allocPrint(p.a, "{s}{s}{s}}}", .{ head, t[0..end], if (end < t.len) ".." else "" });
    }

    fn walkSnippet(p: *Pass, f: *File, x: parse.Snippet, env: Env, place: ?Reason, quiet: bool) E!void {
        var ns: std.ArrayList(Name) = .empty;
        for (x.params) |s| try ns.append(p.a, .{ .name = s.text(f.in.src), .state = "a parameter of a snippet" });
        try p.walk(f, x.body, try p.with(env, ns.items), place orelse try p.why(f, x.open, "it is in a snippet", .{}), quiet);
    }

    fn walkElement(p: *Pass, f: *File, el: parse.Element, env: Env, place: ?Reason, quiet: bool) E!void {
        const src = f.in.src;
        const tag = el.tag.text(src);
        if (el.load != null or eql(u8, tag, head_tag)) return;
        if (eql(u8, tag, title_tag)) {
            const w = place orelse try p.seq(f, el.kids, env);
            if (w) |r| p.titleLive(r);
            return p.row(f, el, p.sizeOf(f, el.kids), w orelse p.titles);
        }
        if (scopem.isComponentTag(tag)) return p.walkUse(f, el, env, place, quiet);
        var self: ?Reason = try p.movedAt(f, el.open, el.tag.end) orelse try p.nested(f, el.open, tag, p.breaks(tag));
        const outer = p.chain;
        defer p.chain = outer;
        p.chain = p.through(tag).of(outer);
        const body = try p.seq(f, el.kids, env);
        // R6: what the element itself does with its children when it mounts.
        for (el.attrs) |at| switch (gen.kindOf(p.app.schema, at)) {
            .bind, .static => self = self orelse try p.why(f, at.name.start, "`{s}` looks at the children when the element mounts", .{at.name.text(src)}),
            else => {},
        };
        if (inList(&readers, tag) or std.mem.indexOfScalar(u8, tag, '-') != null)
            self = self orelse try p.why(f, el.open, "`<{s}>` looks at its children when it mounts", .{tag});
        const inner = place orelse self;
        if (std.mem.startsWith(u8, tag, "boink:")) return p.walk(f, el.kids, env, inner, quiet);
        if (el.kids.len == 0 or p.blank(f, el.kids)) return;
        const bytes = p.sizeOf(f, el.kids);
        if (body) |w| {
            const n0 = f.parts.items.len;
            try p.walk(f, el.kids, env, inner, quiet);
            if (quiet or !p.final) return;
            // The innermost element with this reason has the row.
            for (f.parts.items[n0..]) |x| if (x.why) |r| if (r.file == w.file and r.pos == w.pos) return;
            return p.row(f, el, bytes, w);
        }
        const no: ?Reason = inner orelse if (inList(&unmarked, tag))
            try p.why(f, el.open, "the content of `<{s}>` cannot be filled later", .{tag})
        else if (bytes < min_bytes and !p.hasHole(f, el.kids))
            try p.why(f, el.open, "the same everywhere, but shorter than {d} bytes", .{min_bytes})
        else
            null;
        if (no == null) {
            if (p.final) try p.scriptsIn(f, el.kids);
            return p.row(f, el, bytes, null);
        }
        if (!quiet) try p.row(f, el, bytes, no);
        try p.walk(f, el.kids, env, inner, true);
    }

    fn walkUse(p: *Pass, f: *File, el: parse.Element, env: Env, place: ?Reason, quiet: bool) E!void {
        const tag = el.tag.text(f.in.src);
        const c = p.comp(f, tag) orelse {
            const w = (try p.why(f, el.open, "`<{s}>` is not a component of this app", .{tag})).?;
            p.titleLive((try p.why(f, el.open, "`<{s}>` is not a component of this app, so boink does not know its titles", .{tag})).?);
            for (el.kids) |k| if (k == .snippet) try p.walkSnippet(f, k.snippet, env, w, quiet);
            return p.walk(f, try p.noSnippets(el.kids), env, place orelse w, quiet);
        };
        if (!c.used) {
            c.used = true;
            p.changed = true;
        }
        const in = try p.useEnv(f, el, c, env);
        p.meet(&c.place, place orelse try p.nested(f, el.open, tag, p.deepOf(c)));
        p.open(&c.above, p.chain);
        for (c.props, c.prop_why) |pr, *w| p.meet(w, in.get(pr).?.why);
        p.meet(&c.slot_why, in.slot);
        for (el.kids) |k| if (k == .snippet) try p.walkSnippet(f, k.snippet, env, place, quiet);
        // R3 for the content: where `c` renders it.
        const outer = p.chain;
        defer p.chain = outer;
        p.chain = p.slotPass(c).of(outer);
        try p.walk(f, try p.noSnippets(el.kids), env, place orelse c.slot_place, quiet);
    }

    fn noSnippets(p: *Pass, kids: []const parse.Node) E![]const parse.Node {
        var o: std.ArrayList(parse.Node) = .empty;
        for (kids) |k| if (k != .snippet) try o.append(p.a, k);
        return o.items;
    }

    fn blank(p: *Pass, f: *const File, ns: []const parse.Node) bool {
        _ = p;
        for (ns) |n| switch (n) {
            .text => |t| if (std.mem.trim(u8, t.text(f.in.src), " \t\r\n").len > 0) return false,
            else => return false,
        };
        return true;
    }

    fn scriptsIn(p: *Pass, f: *const File, ns: []const parse.Node) E!void {
        for (ns) |n| switch (n) {
            .element => |el| {
                const tag = el.tag.text(f.in.src);
                if (eql(u8, tag, "script")) {
                    const at: At = .{ .file = f.id, .pos = el.open };
                    for (p.scripts.items) |x| {
                        if (std.meta.eql(x, at)) break;
                    } else try p.scripts.append(p.a, at);
                }
                if (scopem.isComponentTag(tag)) if (p.comp(f, tag)) |c| if (!c.scripted) {
                    c.scripted = true;
                    try p.scriptsIn(c, c.nodes);
                };
                try p.scriptsIn(f, el.kids);
            },
            .if_ => |x| {
                for (x.arms) |arm| try p.scriptsIn(f, arm.body);
                if (x.else_) |e| try p.scriptsIn(f, e);
            },
            .each => |x| {
                try p.scriptsIn(f, x.body);
                if (x.else_) |e| try p.scriptsIn(f, e);
            },
            .key => |x| try p.scriptsIn(f, x.body),
            .match_ => |x| for (x.cases) |c| try p.scriptsIn(f, c.body),
            else => {},
        };
    }

    // ---- merged cases ----

    /// The component of a case that can be one with its neighbours: the body is one use, the
    /// pattern binds nothing and is not `_`, and there is no guard.
    fn caseOf(p: *Pass, f: *const File, c: parse.Case) E!?*File {
        if (c.guard != null) return null;
        for (c.pat.toks) |t| if (t.kind == .lower and !lex.isKeyword(f.in.src[t.start..t.end])) return null;
        const pat = std.mem.trim(u8, c.pat.span.text(f.in.src), " \t\r\n");
        if (pat.len == 0 or pat[0] == '_') return null;
        const n = p.lone(f, c.body) orelse return null;
        if (n != .element) return null;
        const tag = n.element.tag.text(f.in.src);
        return if (scopem.isComponentTag(tag)) p.comp(f, tag) else null;
    }

    fn lone(p: *Pass, f: *const File, ns: []const parse.Node) ?parse.Node {
        var r: ?parse.Node = null;
        for (ns, 0..) |n, i| {
            if (p.blank(f, ns[i .. i + 1])) continue;
            if (r != null) return null;
            r = n;
        }
        return r;
    }

    /// Notes the candidates; `done` keeps those whose components have a static root.
    fn mergeCases(p: *Pass, f: *File, x: parse.Match) E!void {
        var i: usize = 0;
        while (i < x.cases.len) {
            const first = try p.caseOf(f, x.cases[i]);
            const root = try p.plainRoot(first) orelse {
                i += 1;
                continue;
            };
            var comps: std.ArrayList(*File) = .empty;
            try comps.append(p.a, first.?);
            var j = i + 1;
            while (j < x.cases.len) : (j += 1) {
                const c = try p.caseOf(f, x.cases[j]);
                const r = try p.plainRoot(c) orelse break;
                if (!eql(u8, r, root)) break;
                try comps.append(p.a, c.?);
            }
            if (j - i > 1) {
                try f.merges.append(p.a, .{ .match = x.open, .from = @intCast(i), .to = @intCast(j), .tag = root });
                try f.merged.append(p.a, comps.items);
            }
            i = j;
        }
    }

    /// The tag of the root of `c` when the browser's version of `c` is only that empty element.
    fn plainRoot(p: *Pass, c0: ?*File) E!?[]const u8 {
        const c = c0 orelse return null;
        const n = p.lone(c, c.nodes) orelse return null;
        if (n != .element or n.element.attrs.len > 0) return null;
        const el = n.element;
        const tag = el.tag.text(c.in.src);
        if (scopem.isComponentTag(tag) or inList(&readers, tag) or inList(&unmarked, tag) or std.mem.indexOfAny(u8, tag, "-:") != null) return null;
        if (c.place != null or c.moved.len > 0 or (p.sizeOf(c, el.kids) < min_bytes and !p.hasHole(c, el.kids))) return null;
        const outer = p.chain;
        defer p.chain = outer;
        p.chain = p.through(tag).of(c.above);
        if (try p.seq(c, el.kids, try p.rootEnv(c)) != null) return null;
        return tag;
    }

    // ---- size ----

    /// About the bytes that the nodes take in the wasm: a text that is in it once counts once.
    fn sizeOf(p: *Pass, f: *const File, ns: []const parse.Node) usize {
        var s: usize = 0;
        for (ns) |n| switch (n) {
            .text => |t| {
                const x = t.text(f.in.src);
                s +|= std.mem.trim(u8, x, " \t\r\n").len;
            },
            .expr => s +|= 16,
            .element => |el| {
                const tag = el.tag.text(f.in.src);
                if (eql(u8, tag, head_tag)) continue;
                if (scopem.isComponentTag(tag)) {
                    if (p.comp(f, tag)) |c| {
                        if (c.size == null) {
                            c.size = 0; // a component that uses itself counts once
                            c.size = p.sizeOf(c, c.nodes);
                        }
                        s +|= c.size.?;
                    }
                } else {
                    // `<b></b>`; a void element has no end tag.
                    s +|= if (inList(p.app.schema.void_elements, tag)) tag.len + 2 else 2 * tag.len + 5;
                    for (el.attrs) |at| s +|= 1 + (at.name.end - at.name.start) + switch (at.value) {
                        .none => @as(usize, 0),
                        .text => |t| 3 + (t.end - t.start),
                        .expr, .mixed => 16,
                    };
                }
                s +|= p.sizeOf(f, el.kids);
            },
            .if_ => |x| {
                s +|= 40;
                for (x.arms) |arm| s +|= p.sizeOf(f, arm.body);
                if (x.else_) |e| s +|= p.sizeOf(f, e);
            },
            .each => |x| {
                s +|= 40 + p.sizeOf(f, x.body);
                if (x.else_) |e| s +|= p.sizeOf(f, e);
            },
            .key => |x| s +|= 40 + p.sizeOf(f, x.body),
            .match_ => |x| {
                s +|= 40;
                for (x.cases) |c| s +|= p.sizeOf(f, c.body);
            },
            .const_, .snippet, .render, .await_ => {},
        };
        return s;
    }

    /// A hole or a block is in the nodes, or in a component there: code that the wasm would have.
    fn hasHole(p: *Pass, f: *const File, ns: []const parse.Node) bool {
        for (ns) |n| switch (n) {
            .element => |el| {
                const tag = el.tag.text(f.in.src);
                if (eql(u8, tag, head_tag)) continue;
                for (el.attrs) |at| if (at.value == .expr or at.value == .mixed) return true;
                if (scopem.isComponentTag(tag)) if (p.comp(f, tag)) |c| {
                    if (c.holes == null) {
                        c.holes = false; // a component that uses itself
                        c.holes = p.hasHole(c, c.nodes);
                    }
                    if (c.holes.?) return true;
                };
                if (p.hasHole(f, el.kids)) return true;
            },
            .text, .render => {},
            else => return true,
        };
        return false;
    }

    /// The bytes of the text, the tags and the plain attributes that the file itself has in the
    /// nodes, for the summary. `r`: only what is in the wasm.
    fn ownText(p: *Pass, f: *const File, ns: []const parse.Node, r: ?FileResult) usize {
        var s: usize = 0;
        for (ns) |n| switch (n) {
            .text => |t| s += std.mem.trim(u8, t.text(f.in.src), " \t\r\n").len,
            .element => |el| {
                const tag = el.tag.text(f.in.src);
                if (r != null and (eql(u8, tag, head_tag) or (eql(u8, tag, title_tag) and p.titles == null))) continue;
                if (!scopem.isComponentTag(tag)) s += if (inList(p.app.schema.void_elements, tag)) tag.len + 2 else 2 * tag.len + 5;
                for (el.attrs) |at| if (at.value == .text) {
                    s += 4 + (at.name.end - at.name.start) + (at.value.text.end - at.value.text.start);
                };
                if (r == null or !r.?.isStatic(el.open)) s += p.ownText(f, el.kids, r);
            },
            .if_ => |x| {
                for (x.arms) |arm| s += p.ownText(f, arm.body, r);
                if (x.else_) |e| s += p.ownText(f, e, r);
            },
            .each => |x| {
                s += p.ownText(f, x.body, r);
                if (x.else_) |e| s += p.ownText(f, e, r);
            },
            .key => |x| s += p.ownText(f, x.body, r),
            .match_ => |x| for (x.cases) |c| {
                s += p.ownText(f, c.body, r);
            },
            .snippet => |x| s += p.ownText(f, x.body, r),
            .render => |x| if (x.fallback) |b| {
                s += p.ownText(f, b, r);
            },
            .await_ => |x| {
                s += p.ownText(f, x.pending, r);
                for ([_]?parse.AwaitPart{ x.then_, x.catch_ }) |part| if (part) |t| {
                    s += p.ownText(f, t.body, r);
                };
            },
            .expr, .const_ => {},
        };
        return s;
    }

    // ---- the files ----

    fn rootEnv(p: *Pass, f: *const File) E!Env {
        var ns: std.ArrayList(Name) = .empty;
        try ns.appendSlice(p.a, f.state);
        for (f.props, f.prop_why) |n, w| try ns.append(p.a, .{ .name = n, .why = w });
        return .{ .names = ns.items, .slot = f.slot_why };
    }

    fn load(p: *Pass, f: *File) E!void {
        const a = p.a;
        const src = f.in.src;
        var d: diagm.Diag = .{ .gpa = a, .file = f.in.file, .src = src };
        var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d, .schema = p.app.schema };
        const file = ps.parseFile() catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Reported => {
                f.broken = true;
                return;
            },
        };
        f.nodes = file.nodes;
        var state: std.ArrayList(Name) = .empty;
        var props: std.ArrayList([]const u8) = .empty;
        var defs: std.ArrayList([]const u8) = .empty;
        try state.append(a, .{ .name = "model", .state = "state" });
        if (f.in.route) |r| {
            for (r.layouts) |l| try state.append(a, .{ .name = l.name, .state = "the state of a layout" });
            try state.append(a, .{ .name = "nav", .state = "live: the query and the fragment are not known at export" });
        }
        for (loadsm.loadsOf(a, src) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Reported => &.{},
        }) |l| try state.append(a, .{ .name = l.name, .state = "a load" });
        for (file.scripts) |s| {
            const info = try parse.scanScript(a, src, s.body);
            if (!s.module) for (info.aliases) |al| {
                const fields = eql(u8, al.name, if (f.in.route != null) "Model" else s.model);
                if (!fields and !eql(u8, al.name, "Props")) continue;
                for (try parse.recordFields(a, al.body) orelse &.{}) |x| if (fields)
                    try state.append(a, .{ .name = x.name, .state = "state" })
                else
                    try props.append(a, x.name);
            };
            var exposed: std.ArrayList(gen.Exposed) = .empty;
            for (info.imports) |line| {
                try gen.exposedNames(a, line, &exposed);
                if (gen.embedName(line)) |n| try defs.append(a, n);
            }
            for (exposed.items) |x| try defs.append(a, x.name);
            for (info.names) |n| {
                const name = n.text(src);
                if (eql(u8, name, "pages")) f.has_pages = true;
                if (eql(u8, name, "guard")) f.has_guard = true;
                try defs.append(a, name);
            }
        }
        // A definition that reads state, itself or through another one, is state. Roc does not
        // allow it in plain code; what boink writes for a load, or a later form, does it.
        var more = true;
        while (more) {
            more = false;
            for (file.scripts) |s| {
                const info = try parse.scanScript(a, src, s.body);
                for (try gen.splitDefs(a, src, info.copy)) |x| {
                    if (x.kind != .value or known(state.items, x.name)) continue;
                    var ep: u32 = 0;
                    const reads = reads: {
                        const toks = lex.lexAll(a, src, x.head, x.last, &ep) catch |e| switch (e) {
                            error.OutOfMemory => return error.OutOfMemory,
                            else => break :reads true,
                        };
                        // `f : T` and `f =` name the definition itself.
                        for (try lex.freeUses(a, src, toks)) |u| if (!eql(u8, u.name, x.name) and known(state.items, u.name)) break :reads true;
                        break :reads false;
                    };
                    if (!reads) continue;
                    try state.append(a, .{ .name = x.name, .state = "a definition that reads state" });
                    more = true;
                }
            }
        }
        f.state = state.items;
        f.props = props.items;
        f.defs = defs.items;
        f.binds = try importsm.bindingsOf(a, f.in.keyOf(), try importsm.scanTemplate(a, src));
        f.prop_why = try a.alloc(?Reason, props.items.len);
        @memset(f.prop_why, null);
        var moved: std.ArrayList(u32) = .empty;
        for (try contentm.check(a, p.app.schema, src, file, .{ .ctx = p, .textOf = readModule, .route = routeOf, .from = f.in.keyOf(), .binds = f.binds })) |w|
            if (!eql(u8, w.title, "CLICKABLE LINK")) try moved.append(a, w.start);
        f.moved = moved.items;
    }

    fn known(ns: []const Name, name: []const u8) bool {
        for (ns) |n| if (eql(u8, n.name, name)) return true;
        return false;
    }

    fn readModule(ctx: *anyopaque, key: []const u8) ?[]const u8 {
        const p: *Pass = @ptrCast(@alignCast(ctx));
        return if (p.byKey(key)) |f| f.in.src else null;
    }

    fn routeOf(ctx: *anyopaque, key: []const u8) ?gen.Route {
        const p: *Pass = @ptrCast(@alignCast(ctx));
        return if (p.byKey(key)) |f| f.in.route else null;
    }

    /// `file` is in the directory of the layout `l`, or below it.
    fn below(l: *const File, file: []const u8) bool {
        const dir = l.in.file[0 .. std.mem.lastIndexOfScalar(u8, l.in.file, '/') orelse return false];
        return file.len > dir.len and std.mem.startsWith(u8, file, dir) and file[dir.len] == '/';
    }

    /// The page of every URL with no other: `[...path]` with no named or required segment.
    fn isNotFound(file: []const u8) bool {
        var it = std.mem.splitScalar(u8, file, '/');
        _ = it.next(); // `routes`
        var rest = false;
        while (it.next()) |s| {
            if (it.index == null) break;
            if (std.mem.startsWith(u8, s, "[...")) rest = true else if (!std.mem.startsWith(u8, s, "(") and !std.mem.startsWith(u8, s, "[[")) return false;
        }
        return rest;
    }

    /// R4 and R5, and the layout above each route file.
    fn routes(p: *Pass) E!void {
        for (p.files) |*f| if (f.role == .page) {
            f.not_found = isNotFound(f.in.file);
        };
        for (p.files) |*f| {
            if (f.role != .page and f.role != .layout) continue;
            for (p.files) |*l| if (l.role == .layout and l != f and below(l, f.in.file)) {
                if (f.parent == null or l.in.file.len > f.parent.?.in.file.len) f.parent = l;
            };
        }
        // The pages with no HTML of their own.
        var shell: ?*File = null;
        for (p.files) |*f| if (f.role == .page) {
            var at: ?*File = f;
            while (at) |x| : (at = x.parent) if (x.has_guard) {
                f.out = try p.why(x, 0, "it has a `guard`, so its HTML file is empty", .{});
            };
            if (f.in.route.?.params.len > 0 and !f.not_found and !f.has_pages) {
                f.out = try p.why(f, 0, "it has no `pages`, so there is no HTML file for it", .{});
                shell = f;
            }
        };
        if (shell) |s| for (p.files) |*f| if (f.not_found) {
            f.out = f.out orelse try p.why(s, 0, "it has no `pages`, so 404.html is empty", .{});
        };
        for (p.files) |*f| if (f.role == .page) {
            var at = f.parent;
            while (at) |l| : (at = l.parent) {
                if (f.out) |w| l.out = l.out orelse w;
                if (f.not_found) l.unknown_route = true;
            }
        };
        for (p.files) |*f| {
            if (f.role == .layout and f.parent == null) f.unknown_route = true;
            if (f.role != .page and f.role != .layout) continue;
            var ns: std.ArrayList(Name) = .empty;
            try ns.appendSlice(p.a, f.state);
            const text = "live here: 404.html does not know its URL";
            if (f.in.route.?.params.len > 0) try ns.append(p.a, .{ .name = "params", .state = if (f.not_found) text else "" });
            // On the page itself `route` is known not to be another page's too, but nobody asks there.
            try ns.append(p.a, .{ .name = "route", .state = if (f.not_found or f.unknown_route) text else "", .unknown_route = !f.not_found and f.unknown_route });
            f.state = ns.items;
        }
    }

    /// What is shown, from `app.roc`, and what is shown out of sight.
    fn roots(p: *Pass) E!void {
        const root = try rootView(p.a, p.app.app_roc);
        // The modules whose `view` Roc code names, the tags of every template, and the modules
        // that boink cannot read.
        var views: std.ArrayList([]const u8) = .empty;
        var tags: std.ArrayList([]const u8) = .empty;
        var unread: std.ArrayList([]const u8) = .empty;
        if (!try viewUses(p.a, p.app.app_roc, &views)) try unread.append(p.a, p.app.app_roc);
        for (p.app.modules) |m| if (!try viewUses(p.a, m, &views)) try unread.append(p.a, m);
        for (p.files) |*g| {
            // A text can say `Routes.view` (the documents of a framework do).
            const code = try p.a.dupe(u8, g.in.src);
            hideText(code, g.nodes);
            try viewsIn(p.a, code, &views);
            for (try scopem.componentsUsed(p.a, g.in.src, g.nodes)) |u| if (!inList(tags.items, u.name)) try tags.append(p.a, u.name);
        }
        const routed = root != null and eql(u8, root.?, "Routes") and count(views.items, "Routes") == 1;
        for (p.files) |*f| {
            const is_root = switch (f.role) {
                .app => root != null and eql(u8, root.?, f.in.module),
                .page, .layout => true,
                .component => false,
            };
            if (is_root) f.used = true;
            if ((f.role == .page or f.role == .layout) and !routed) f.out = try p.why(f, 0, "`app.roc` does not show `Routes.view` as its whole view", .{});
            const shown: usize = @intFromBool(is_root and f.role == .app);
            const seen = count(views.items, f.in.module) > shown or (f.role != .component and inList(tags.items, f.in.module)) or
                for (unread.items) |m| {
                    if (std.mem.indexOf(u8, m, f.in.module) != null) break true;
                } else false;
            if (!seen) continue;
            f.used = true;
            f.out = try p.why(f, 0, "Roc code shows `{s}.view`, and boink does not see where", .{f.in.module});
            for (f.prop_why) |*w| w.* = f.out;
            f.slot_why = f.out;
        }
    }

    fn done(p: *Pass) E!Result {
        const out = try p.a.alloc(FileResult, p.files.len);
        // `roots` read the uses of a `view`.
        var ops: std.StringHashMapUnmanaged(void) = .empty;
        try opsIn(p.a, p.app.app_roc, &ops);
        for (p.app.modules) |m| try opsIn(p.a, m, &ops);
        for (p.files) |*f| try opsIn(p.a, f.in.src, &ops);
        for (p.files, out) |*f, *o| {
            const whole = p.wholeWhy(f);
            if (f.used) if (whole) |w| {
                f.parts.clearRetainingCapacity();
                f.merges.clearRetainingCapacity();
                f.merged.clearRetainingCapacity();
                try f.parts.append(p.a, .{ .open = 0, .tag = "", .bytes = p.sizeOf(f, f.nodes), .why = w });
            };
            std.sort.insertion(Part, f.parts.items, {}, struct {
                fn lt(_: void, x: Part, y: Part) bool {
                    return x.open < y.open;
                }
            }.lt);
            o.* = .{ .in_wasm = f.used, .gone = !f.used and !f.broken and f.role == .component and !ops.contains(f.in.module), .whole = if (f.used) whole else null, .parts = f.parts.items, .merges = &.{} };
        }
        for (p.files, out) |*f, *o| {
            // A merged case is an empty element, so each of its components has to be one too.
            var merges: std.ArrayList(Merge) = .empty;
            next: for (f.merges.items, f.merged.items) |m, comps| {
                for (comps) |c| if (!out[c.id].isStatic(p.lone(c, c.nodes).?.element.open)) continue :next;
                try merges.append(p.a, m);
            }
            o.merges = merges.items;
            o.text = p.ownText(f, f.nodes, null);
            o.in_text = if (f.used) p.ownText(f, f.nodes, o.*) else 0;
        }
        // The case has the element of a merged component.
        for (p.files, out) |*f, o| if (o.merges.len > 0) for (f.merged.items) |comps| for (comps) |c| {
            out[c.id].in_text = 0;
        };
        return .{ .files = out, .titles = p.titles, .scripts = p.scripts.items, .rounds = 0 };
    }

    fn wholeWhy(p: *Pass, f: *const File) ?Reason {
        return f.out orelse p.placeOf(f);
    }

    /// R3 for the whole file.
    fn placeOf(_: *Pass, f: *const File) ?Reason {
        return f.place orelse if (f.parent) |l| l.slot_place else null;
    }
};

fn count(list: []const []const u8, s: []const u8) usize {
    var n: usize = 0;
    for (list) |x| n += @intFromBool(eql(u8, x, s));
    return n;
}

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

/// The text of the nodes, not of their holes, as spaces.
fn hideText(src: []u8, ns: []const parse.Node) void {
    for (ns) |n| switch (n) {
        .text => |t| @memset(src[t.start..t.end], ' '),
        .element => |el| hideText(src, el.kids),
        .if_ => |x| {
            for (x.arms) |arm| hideText(src, arm.body);
            if (x.else_) |e| hideText(src, e);
        },
        .each => |x| {
            hideText(src, x.body);
            if (x.else_) |e| hideText(src, e);
        },
        .key => |x| hideText(src, x.body),
        .match_ => |x| for (x.cases) |c| hideText(src, c.body),
        .snippet => |x| hideText(src, x.body),
        .render => |x| if (x.fallback) |b| hideText(src, b),
        .await_ => |x| {
            hideText(src, x.pending);
            for ([_]?parse.AwaitPart{ x.then_, x.catch_ }) |part| if (part) |t| hideText(src, t.body);
        },
        .expr, .const_ => {},
    };
}

/// Each `Module` of a `Module.view` in the text of a template (white space around the dot
/// allowed), and of an import that gives a module another name (not one by path) or exposes its `view`.
fn viewsIn(a: Allocator, src: []const u8, out: *std.ArrayList([]const u8)) E!void {
    const ims = try importsm.scan(a, src);
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, src, at, "view")) |k| {
        at = k + 4;
        if (at < src.len and isWord(src[at])) continue;
        const b = std.mem.trimEnd(u8, src[0..k], " \t\r\n");
        if (b.len == 0 or b[b.len - 1] != '.') continue;
        const m = std.mem.trimEnd(u8, b[0 .. b.len - 1], " \t\r\n");
        var s = m.len;
        while (s > 0 and isWord(m[s - 1])) s -= 1;
        if (s < m.len) try out.append(a, importsm.moduleName(ims, m[s..]));
    }
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |l| {
        if (!std.mem.startsWith(u8, l, "import ")) continue;
        var it = std.mem.tokenizeAny(u8, l["import ".len..], " \t\r[,]");
        const path = it.next() orelse continue;
        const by_path = importsm.parse(l, 0).?.isPath();
        const m = if (by_path) importsm.lastPart(path) else path;
        while (it.next()) |w| if ((eql(u8, w, "as") and !by_path) or eql(u8, w, "view")) try out.append(a, m);
    }
}

/// Each `Module` of a `Module.ops` in a text.
fn opsIn(a: Allocator, src: []const u8, out: *std.StringHashMapUnmanaged(void)) E!void {
    const ims = try importsm.scan(a, src);
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, src, at, "ops")) |k| {
        at = k + 3;
        const b = std.mem.trimEnd(u8, src[0..k], " \t\r\n");
        if (b.len == 0 or b[b.len - 1] != '.') continue;
        const m = std.mem.trimEnd(u8, b[0 .. b.len - 1], " \t\r\n");
        var s = m.len;
        while (s > 0 and isWord(m[s - 1])) s -= 1;
        if (s < m.len) try out.put(a, importsm.moduleName(ims, m[s..]), {});
    }
}

/// The top-level pieces of a Roc module: each starts at a name in column 0.
fn chunks(a: Allocator, src: []const u8) E!?[]const []const lex.Tok {
    var ep: u32 = 0;
    const toks = lex.lexAll(a, src, 0, src.len, &ep) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
    var out: std.ArrayList([]const lex.Tok) = .empty;
    var from: usize = 0;
    for (toks, 0..) |t, i| if (i > 0 and (t.kind == .lower or t.kind == .upper) and src[t.start - 1] == '\n') {
        try out.append(a, toks[from..i]);
        from = i;
    };
    if (from < toks.len) try out.append(a, toks[from..]);
    return out.items;
}

/// The modules whose view a `.roc` module can show, outside its `expect`s: each `Module.view`,
/// and each import that gives a module or its `view` another name (twice: never the one plain use
/// of `app.roc`). False: boink cannot read the text.
fn viewUses(a: Allocator, src: []const u8, out: *std.ArrayList([]const u8)) E!bool {
    const ims = try importsm.scan(a, src);
    for (try chunks(a, src) orelse return false) |c| {
        const T = struct {
            fn is(s: []const u8, ts: []const lex.Tok, i: usize, w: []const u8) bool {
                return i < ts.len and eql(u8, s[ts[i].start..ts[i].end], w);
            }
        };
        if (T.is(src, c, 0, "expect")) continue;
        const import = T.is(src, c, 0, "import");
        for (c, 0..) |t, i| {
            if (t.kind != .upper) continue;
            const m = src[t.start..t.end];
            if (T.is(src, c, i + 1, ".") and T.is(src, c, i + 2, "view")) try out.append(a, importsm.moduleName(ims, m));
            if (!import) continue;
            const by_path = i > 0 and T.is(src, c, i - 1, "/");
            const other = (T.is(src, c, i + 1, "as") and !by_path) or (T.is(src, c, i + 1, "exposing") and for (c[i..], i..) |_, k| {
                if (T.is(src, c, k, "view")) break true;
            } else false);
            if (other) try out.appendSlice(a, &.{ m, m });
        }
    }
    return true;
}

/// The module `X` of an `app.roc` whose whole view is `X.view`: `main = App.{ .., view, .. }`
/// with `view = X.view`, or `view: X.view` in `main`. Null: another shape, so the place of each
/// template is not known.
fn rootView(a: Allocator, src: []const u8) E!?[]const u8 {
    const t = struct {
        fn text(s: []const u8, x: lex.Tok) []const u8 {
            return s[x.start..x.end];
        }
        fn is(s: []const u8, ts: []const lex.Tok, i: usize, w: []const u8) bool {
            return i < ts.len and eql(u8, s[ts[i].start..ts[i].end], w);
        }
    };
    const cs = try chunks(a, src) orelse return null;
    var root: ?[]const u8 = null;
    var from_def: ?[]const u8 = null;
    var short = false;
    for (cs) |c| {
        const head = t.text(src, c[0]);
        if (eql(u8, head, "app") or eql(u8, head, "import") or eql(u8, head, "expect")) continue;
        if (c.len > 1 and c[1].kind == .colon) continue; // an annotation
        if (eql(u8, head, "main")) {
            if (!(t.is(src, c, 1, "=") and t.is(src, c, 2, "App") and t.is(src, c, 3, ".") and t.is(src, c, 4, "{"))) return null;
            if (lex.matching(c, 4) != c.len - 1) return null;
            for (c, 0..) |x, i| {
                if (x.kind != .lower or !eql(u8, t.text(src, x), "view") or c[i - 1].kind == .dot) continue;
                if (c[i - 1].kind != .comma and i != 5) return null;
                if (t.is(src, c, i + 1, ",") or t.is(src, c, i + 1, "}")) {
                    short = true;
                } else if (t.is(src, c, i + 1, ":") and i + 5 < c.len and c[i + 2].kind == .upper and t.is(src, c, i + 3, ".") and t.is(src, c, i + 4, "view") and (t.is(src, c, i + 5, ",") or t.is(src, c, i + 5, "}"))) {
                    root = t.text(src, c[i + 2]);
                } else return null;
            }
            continue;
        }
        if (eql(u8, head, "view")) {
            if (c.len != 5 or !t.is(src, c, 1, "=") or c[2].kind != .upper or !t.is(src, c, 3, ".") or !t.is(src, c, 4, "view")) return null;
            from_def = t.text(src, c[2]);
            continue;
        }
    }
    if (short) root = from_def;
    return if (root) |r| importsm.moduleName(try importsm.scan(a, src), r) else null;
}

/// Find the static content of the app.
pub fn find(a: Allocator, app: App) E!Result {
    const files = try a.alloc(File, app.files.len);
    for (app.files, files, 0..) |s, *f, i| f.* = .{ .id = @intCast(i), .in = s, .role = .component };
    var p: Pass = .{ .a = a, .app = app, .files = files };
    for (files) |*f| {
        try p.load(f);
        f.role = if (f.in.route) |r| switch (r.role) {
            .page => .page,
            .layout => .layout,
        } else if (f.broken or try isComponent(a, app.schema, f.in.src)) .component else .app;
    }
    try p.routes();
    try p.roots();
    var rounds: u32 = 0;
    while (true) {
        rounds += 1;
        p.changed = false;
        for (files) |*f| f.memo = null;
        for (files) |*f| if (f.used and !f.broken) {
            p.chain = f.above | if (f.parent) |l| l.slot_above else 0;
            if (f.out != null) try p.walk(f, f.nodes, try p.rootEnv(f), p.placeOf(f), false);
            p.shell = f.out != null;
            try p.walk(f, f.nodes, try p.rootEnv(f), p.wholeWhy(f), false);
            p.shell = false;
        };
        if (p.final) break;
        // Nothing changed: once more, to write the rows.
        if (!p.changed) p.final = true;
    }
    var r = try p.done();
    r.rounds = rounds;
    return r;
}

fn isComponent(a: Allocator, sc: *const schemam.Schema, src: []const u8) E!bool {
    var d: diagm.Diag = .{ .gpa = a, .file = "", .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d, .schema = sc };
    const file = ps.parseFile() catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Reported => return true,
    };
    for (file.scripts) |s| if (!s.module) return s.component;
    return false;
}

// ---- the build summary ----

/// STATIC SCRIPT (8): a `<script>` whose element is made from a fetched page never runs.
pub fn warnings(a: Allocator, app: App, r: Result) E![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    for (r.scripts) |s| {
        const f = app.files[s.file];
        var d: diagm.Diag = .{ .gpa = a, .file = if (f.path.len > 0) f.path else f.file, .src = f.src, .up = f.up };
        try d.warn(s.pos, "STATIC SCRIPT", "This script does not run when the reader comes by a link. Use a custom element, or put it in `www/index.html`.", .{});
        try o.appendSlice(a, d.out.items);
    }
    return o.items;
}

/// The lines of the build summary (4.5): the wasm with its gzip size, how much of the text of the
/// templates is in it, and each file with more than 4 kB there with the reason of its largest part.
pub fn summary(a: Allocator, app: App, r: Result, gzip: usize) E![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    var all: usize = 0;
    var in: usize = 0;
    var big: std.ArrayList(u32) = .empty;
    for (r.files, 0..) |f, i| {
        all += f.text;
        in += f.in_text;
        if (f.in_text > 4096) try big.append(a, @intCast(i));
    }
    try o.print(a, "wasm: {d} kB gzip; {d} kB of {d} kB of text is in it\n", .{ kB(gzip), kB(in), kB(all) });
    std.sort.insertion(u32, big.items, r, struct {
        fn lt(res: Result, x: u32, y: u32) bool {
            return res.files[x].in_text > res.files[y].in_text;
        }
    }.lt);
    const most = 12;
    const shown = big.items[0..@min(most, big.items.len)];
    var wide: usize = 0;
    for (shown) |i| wide = @max(wide, locate(app.files[i], 0).file.len);
    for (shown) |i| {
        var part: ?Part = null;
        for (r.files[i].parts) |x| if (x.why != null and (part == null or x.bytes > part.?.bytes)) {
            part = x;
        };
        const s = app.files[i];
        const name = locate(s, 0).file;
        try o.print(a, "{d: >5} kB  {s}", .{ kB(r.files[i].in_text), name });
        if (part) |x| {
            try o.appendNTimes(a, ' ', wide - name.len + 2);
            const w = x.why.?;
            if (x.tag.len > 0) {
                const lc = locate(s, x.open).lc;
                try o.print(a, "the <{s}> at {d}:{d}: ", .{ x.tag, lc.line, lc.col });
            }
            try o.appendSlice(a, w.text);
            const at = locate(app.files[w.file], w.pos);
            // The place of a reason about a whole file says nothing.
            if (w.pos > 0) {
                if (w.file == i) try o.print(a, " ({d}:{d})", .{ at.lc.line, at.lc.col }) else try o.print(a, " ({f})", .{at});
            } else if (w.file != i) try o.print(a, " ({s})", .{at.file});
        }
        try o.append(a, '\n');
    }
    if (big.items.len > most) try o.print(a, "  and {d} more files\n", .{big.items.len - most});
    return o.items;
}

fn kB(n: usize) usize {
    return (n + 500) / 1000;
}

// ---- boink explain ----

/// `file:line:col` of an offset, in the plugin's source when it has a place there.
pub fn locate(s: Source, pos: u32) diagm.Loc {
    const lc = diagm.lineCol(s.src, pos);
    if (s.map) |m| if (m.resolve(lc.line, lc.col)) |x|
        return .{ .file = m.source orelse s.file, .lc = .{ .line = x.line, .col = x.col } };
    // The whole file.
    if (pos == 0) if (s.map) |m| return .{ .file = m.source orelse s.file, .lc = lc };
    return .{ .file = s.file, .lc = lc };
}

/// The rows of `files[k]`: `html` with its size, or `live` with the reason and its place.
/// `json`: objects for the array of `boink explain --json`, each on a line of its own, with
/// commas between them.
pub fn report(a: Allocator, app: App, r: Result, k: usize, json: bool) E![]const u8 {
    const f = r.files[k];
    var o: std.ArrayList(u8) = .empty;
    const none: Part = .{ .open = 0, .tag = "" };
    const rows: []const Part = if (f.parts.len > 0) f.parts else &.{none};
    for (rows, 0..) |x, i| {
        const at = locate(app.files[k], x.open);
        const what = if (x.tag.len > 0) try std.fmt.allocPrint(a, "<{s}>", .{x.tag}) else "the whole file";
        // A file with no row: static content alone uses it, or it has no element with content.
        const kind = if (x.why != null or f.in_wasm and x.tag.len == 0) "live" else "html";
        var text: []const u8 = undefined;
        if (x.why) |w| {
            text = try std.fmt.allocPrint(a, "{s} ({f})", .{ w.text, locate(app.files[w.file], w.pos) });
        } else if (x.tag.len > 0) {
            text = try std.fmt.allocPrint(a, "about {d} bytes", .{x.bytes});
        } else text = if (f.in_wasm) "it has no element with content" else "not in the wasm: only static content uses it, or nothing does";
        if (json) {
            try o.print(a, "  {f}{s}\n", .{ std.json.fmt(.{ .file = at.file, .line = at.lc.line, .col = at.lc.col, .kind = kind, .what = what, .bytes = x.bytes, .text = text }, .{ .whitespace = .minified }), if (i + 1 < rows.len) "," else "" });
        } else try o.print(a, "{f}  {s}  {s}  {s}\n", .{ at, kind, what, text });
    }
    return o.items;
}

// ---- tests ----

const testing = std.testing;
const long = "A sentence that is long enough to go out of the wasm by itself, so that rule 8 keeps quiet.";
const plain_app = "app [Model, main] { core: \"c\", pf: platform \"p\" }\n\nimport Page\n\nmain = App.{ init!, view, ops }\n\nview : View(Model)\nview = Page.view\n";
const route_app = "import Routes\nmain = App.{ init!, view, ops }\nview = Routes.view\n";
const state_n = "<script lang=\"roc\">\nModel : { n : U64, open : Bool }\n</script>\n";

const TestFile = struct { []const u8, []const u8 };

fn testApp(a: Allocator, ts: []const TestFile, app_roc: []const u8) !App {
    var files: std.ArrayList(Source) = .empty;
    for (ts) |t| {
        const name = t[0];
        if (std.mem.startsWith(u8, name, "routes/")) {
            const page = std.mem.endsWith(u8, name, "Page.boink");
            // `RoutesDocsSlugPage`, as the route scan names it.
            var m: std.ArrayList(u8) = .empty;
            var it = std.mem.tokenizeAny(u8, name[0 .. name.len - ".boink".len], "/[].()=");
            while (it.next()) |w| {
                try m.append(a, std.ascii.toUpper(w[0]));
                try m.appendSlice(a, w[1..]);
            }
            var layouts: std.ArrayList(gen.Route.Layout) = .empty;
            for (ts) |l| if (std.mem.endsWith(u8, l[0], "/Layout.boink") and !eql(u8, l[0], name) and std.mem.startsWith(u8, name, l[0][0 .. l[0].len - "Layout.boink".len]))
                try layouts.append(a, .{ .name = "root", .module = "RoutesLayout" });
            try files.append(a, .{ .file = name, .module = m.items, .src = t[1], .route = .{
                .role = if (page) .page else .layout,
                .params = if (page and std.mem.indexOfScalar(u8, name, '[') != null) "{ slug : Str }" else "",
                .layouts = layouts.items,
            } });
        } else try files.append(a, .{ .file = name, .module = std.fs.path.stem(name), .key = name[0 .. name.len - ".boink".len], .src = t[1] });
    }
    return .{ .files = files.items, .app_roc = app_roc };
}

/// The rows of the first file of `ts`, without its name.
fn rowsOf(a: Allocator, ts: []const TestFile, app_roc: []const u8) ![]const u8 {
    const app = try testApp(a, ts, app_roc);
    const text = try report(a, app, try find(a, app), 0, false);
    return std.mem.replaceOwned(u8, a, text, try std.fmt.allocPrint(a, "{s}:", .{ts[0][0]}), "");
}

/// `gone` of the first file of `ts`.
fn goneOf(a: Allocator, ts: []const TestFile, app_roc: []const u8) !bool {
    const r = try find(a, try testApp(a, ts, app_roc));
    return (try r.files[0].forGen(a, r.titles == null)).gone;
}

fn expectRow(rows: []const u8, want: []const u8) !void {
    var it = std.mem.splitScalar(u8, rows, '\n');
    while (it.next()) |l| if (std.mem.indexOf(u8, l, want) != null) return;
    std.debug.print("no row with `{s}` in\n{s}\n", .{ want, rows });
    return error.TestExpectedEqual;
}

/// The content `body` of one `<p id="t">` in an app template with the state `n` and `open`:
/// null when it is static, else the reason.
fn whyOf(a: Allocator, script: []const u8, body: []const u8, more: []const TestFile) !?[]const u8 {
    const src = try std.fmt.allocPrint(a, "<script lang=\"roc\">\n{s}\nModel : {{ n : U64, open : Bool, names : List(Str) }}\n</script>\n<main><b>{{n}}</b><section id=\"t\">{s}<i>" ++ long ++ "</i></section></main>", .{ script, body });
    var ts: std.ArrayList(TestFile) = .empty;
    try ts.append(a, .{ "Page.boink", src });
    try ts.appendSlice(a, more);
    const app = try testApp(a, ts.items, plain_app);
    const r = try find(a, app);
    const at: u32 = @intCast(std.mem.indexOf(u8, src, "<section id").?);
    if (r.files[0].isStatic(at)) return null;
    var d: diagm.Diag = .{ .gpa = a, .file = "", .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d };
    _ = ps.parseFile() catch return "does not parse";
    for (r.files[0].parts) |p| if (p.open >= at) if (p.why) |w| return w.text;
    return "live";
}

const Case = struct { script: []const u8 = "", body: []const u8, why: ?[]const u8 = null, more: []const TestFile = &.{} };

fn runCases(cases: []const Case) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var failed = false;
    for (cases) |c| {
        const got = try whyOf(a, c.script, c.body, c.more);
        const ok = if (c.why) |w| got != null and std.mem.indexOf(u8, got.?, w) != null else got == null;
        if (ok) continue;
        failed = true;
        std.debug.print("{s}\n  want {s}\n  got  {s}\n", .{ c.body, c.why orelse "static", got orelse "static" });
    }
    if (failed) return error.TestUnexpectedResult;
}

test "R1: the free names of an expression decide" {
    try runCases(&.{
        .{ .body = "plain" },
        .{ .body = "{n}", .why = "`n` is state" },
        .{ .body = "{model.n}", .why = "`model` is state" },
        .{ .script = "limit = 5", .body = "{limit} {limit + 1}" },
        .{ .script = "import Nav\nimport Nav exposing [docs]", .body = "{Nav.title(\"a\")} {docs.len()}" },
        .{ .script = "import \"a.txt\" as text : Str", .body = "{text}" },
        // A script function gets the model as an argument only, however deep it goes.
        .{ .script = "left = |m| m.n\nlabel = |m| left(m)", .body = "{label(model)}", .why = "`model` is state" },
        .{ .script = "left = |m| m.n", .body = "{left({ n: 1 })}" },
        // A load is a definition of the script and is state; so is what is made from one.
        .{ .script = "user = names.at(1).from(get!)", .body = "{user}", .why = "`user` is a load" },
        .{ .script = "user = names.at(1).from(get!)\nshown = user\nagain = shown", .body = "{again}", .why = "`again` is a definition that reads state" },
        .{ .script = "copy = n", .body = "{copy}", .why = "a definition that reads state" },
        // A name nobody defines.
        .{ .body = "{lost}", .why = "boink does not know `lost`" },
        // Lambdas: one that captures state; parameters and block locals.
        .{ .body = "{[1, 2].map(|x| x + n).len()}", .why = "`n` is state" },
        .{ .body = "{[1, 2].map(|x| x + 1).len()}" },
        .{ .body = "{{ y = 2\n y + 1 }}" },
        // A parameter with the name of a field: static in truth, live to be sure.
        .{ .body = "{[1, 2].map(|n| n + 1).len()}", .why = "`n` is state" },
        // A field and a label with the name of state are not it.
        .{ .script = "r = { n: 1 }", .body = "{r.n} {f({ n: 1 })}\u{20}", .why = "does not know `f`" },
        .{ .script = "r = { n: 1 }\nf = |x| x.n", .body = "{r.n} {f({ n: 1 })}" },
        .{ .script = "f = |x| x.n", .body = "{f({ n })}", .why = "`n` is state" },
        .{ .body = "{\"a ${n.to_str()} b\"}", .why = "`n` is state" },
        // After a one-line arm, or a lambda in an `if`, freeUses still has the name in scope.
        .{ .body = "{match 1 { 2 => 3, n => n, _ => n }}", .why = "`n` is state" },
        .{ .script = "f = 1", .body = "{(if f == 1 |n| n else |_| n)(3)}", .why = "`n` is state" },
        // Effects, and a crash: the same crash at export.
        .{ .script = "now! = |{}| 1", .body = "{now!({})}", .why = "`now!` has an effect" },
        .{ .script = "import Clock", .body = "{Clock.now!({})}", .why = "`now!` has an effect" },
        .{ .script = "never = |_| crash \"no\"", .body = "{never(1)}" },
        .{ .body = "{if n > 1 { crash \"x\" } else \"a\"}", .why = "`n` is state" },
        // Attributes and their parts.
        .{ .body = "<u title={n}>a</u>", .why = "`n` is state" },
        .{ .body = "<u title=\"a {n}\">a</u>", .why = "`n` is state" },
        .{ .body = "<u class:on={open}>a</u>", .why = "`open` is state" },
        .{ .body = "<u style:color={\"red\"} class:on={1 == 1} title=\"b\">a</u>" },
    });
}

test "R1: names of blocks" {
    try runCases(&.{
        .{ .script = "docs = [\"a\", \"b\"]", .body = "{#each docs as d, i (d)}<u>{d} {i}</u>{/each}" },
        .{ .script = "docs = [\"a\", \"b\"]", .body = "{#each docs as d (d.concat(n.to_str()))}<u>{d}</u>{/each}", .why = "`n` is state" },
        .{ .script = "docs = [\"a\"]", .body = "{#each docs as d}<u>{d}{n}</u>{/each}", .why = "`n` is state" },
        .{ .script = "docs = [(1, \"a\")]", .body = "{#each docs as (id, name) (id)}<u>{name}</u>{:else}none{/each}" },
        .{ .body = "{#each names as d (d)}<u>{d}</u>{/each}", .why = "`names` is state" },
        .{ .script = "docs = [1]", .body = "{#each docs as d (d) lazy}<u>{d}</u>{/each}", .why = "a lazy list" },
        .{ .body = "{@const k = 2}<u>{k}</u>" },
        .{ .body = "{@const k = n + 1}<u>{k}</u>", .why = "`n` is state" },
        .{ .script = "x = 2", .body = "{#if x > 1}<u>a</u>{:else}<u>b</u>{/if}" },
        .{ .body = "{#if open}<u>a</u>{/if}", .why = "`open` is state" },
        .{ .script = "x = 2", .body = "{#if x > 1}<u>a</u>{:else if open}<u>b</u>{/if}", .why = "`open` is state" },
        .{ .script = "x = 2", .body = "{#key x as k}<u>{k}</u>{/key}" },
        .{ .body = "{#key n}<u>a</u>{/key}", .why = "`n` is state" },
        .{ .script = "x = Ok(1)", .body = "{#match x}{:case Ok(v) if v > 1}<u>{v}</u>{:case _}<u>b</u>{/match}" },
        .{ .script = "x = Ok(1)", .body = "{#match x}{:case Ok(v) if v > n}<u>{v}</u>{:case _}<u>b</u>{/match}", .why = "`n` is state" },
        // Shadowing: the inner name counts, in both directions.
        .{ .script = "docs = [1]\nother = 2", .body = "{#each docs as d (d)}{@const x = d}<u>{x}</u>{/each}" },
        .{ .script = "docs = [1]", .body = "{#each docs as d (d)}{#each names as d (d)}<u>{d}</u>{/each}{/each}", .why = "`names` is state" },
        .{ .script = "docs = [1]", .body = "{@const d = n}{#each docs as d (d)}<u>{d}</u>{/each}", .why = "`n` is state" },
    });
}

test "R2: what may not be in the content" {
    try runCases(&.{
        .{ .body = "<button onclick={|_| n = 1}>a</button>", .why = "the handler `onclick`" },
        .{ .body = "<input bind:value={n} />", .why = "`bind:value`" },
        .{ .body = "<u transition:fade>a</u>", .why = "`transition:fade`" },
        .{ .body = "<u in:fade>a</u>", .why = "`in:fade`" },
        .{ .body = "<u out:fade>a</u>", .why = "`out:fade`" },
        .{ .script = "docs = [1]", .body = "{#each docs as d (d)}<u animate:flip>a</u>{/each}", .why = "`animate:flip`" },
        .{ .body = "<boink:every ms=\"100\" on={|_| n = 1} />", .why = "`<boink:every>` runs in the browser" },
        .{ .body = "<boink:port name=\"a\" on={|_| n = 1} />", .why = "`<boink:port>`" },
        .{ .body = "<boink:effect do={|_| {}} />", .why = "`<boink:effect>`" },
        .{ .body = "{#await get!(1)}a{:then v}{v}{/await}", .why = "`{#await}`" },
        .{ .script = "user = names.at(1).from(get!)", .body = "{@load user}", .why = "a load" },
        .{ .script = "import Chart", .body = "{@render Chart.view}", .why = "a rendered value" },
        .{ .body = "{#snippet s(v)}<b>{v}</b>{/snippet}", .why = "a snippet" },
        // Static, though they are special: `<style>`, `<script>`, a custom element, an uncontrolled field.
        .{ .body = "<style>p { color: red }</style>" },
        .{ .body = "<script>go()</script>" },
        .{ .body = "<code-pane lang=\"roc\"><pre>x = 1</pre></code-pane>" },
        .{ .body = "<code-pane onedit={|_| n = 1}><pre>x = 1</pre></code-pane>", .why = "the handler `onedit`" },
        .{ .body = "<select><option value=\"a\" selected>A</option></select><input value=\"x\" />" },
        // What the HTML of a page cannot say: the runtime sets a property.
        .{ .body = "<select value=\"b\"><option value=\"a\">A</option><option value=\"b\">B</option></select>", .why = "`value` of `<select>` is set by the runtime" },
        .{ .body = "<input type=\"checkbox\" indeterminate={1 == 1} />", .why = "`indeterminate` of `<input>`" },
        // What the browser's parser changes.
        .{ .body = "<p>a<div>b</div></p>", .why = "parser" },
        .{ .body = "<table>text<tr><td>a</td></tr></table>", .why = "parser" },
        .{ .body = "<table><tr><td>a</td></tr></table>" },
    });
}

const box = "<script lang=\"roc\" component>\nProps : { label : Str }\n</script>\n<div><h3>{label}</h3>{@render children()}</div>\n";
const twice = "<script lang=\"roc\" component>\nBinds : { c : U64 }\n</script>\n<b>{c}</b>\n";
const tree = "<script lang=\"roc\" component>\nProps : { depth : U64 }\n</script>\n<div>{#if depth > 0}<Tree depth={depth - 1} /><Tree depth={depth - 1} />{/if}</div>\n";

test "R2, R7: components are read with the props and the content of the use" {
    try runCases(&.{
        .{ .body = "<Box label=\"a\">b</Box>", .more = &.{.{ "Box.boink", box }} },
        .{ .body = "<Box label={n}>b</Box>", .why = "`n` is state", .more = &.{.{ "Box.boink", box }} },
        .{ .body = "<Box label=\"a\">{n}</Box>", .why = "`n` is state", .more = &.{.{ "Box.boink", box }} },
        .{ .body = "<Box>b</Box>", .why = "the prop `label` has no value", .more = &.{.{ "Box.boink", box }} },
        .{ .body = "<Twice bind:c={n} />", .why = "`bind:c`", .more = &.{.{ "Twice.boink", twice }} },
        .{ .body = "<Tree depth={3} />", .why = "uses itself", .more = &.{.{ "Tree.boink", tree }} },
        .{ .body = "<Other a=\"b\" />", .why = "is not a component of this app" },
        // `ui.Box` is the component of a package, whatever file is beside the template.
        .{ .script = "import ui.Box", .body = "<Box label=\"a\">b</Box>", .why = "is not a component of this app", .more = &.{.{ "Box.boink", box }} },
        .{ .script = "import Card as Box", .body = "<Box label=\"a\">b</Box>", .why = "is not a component of this app", .more = &.{.{ "Box.boink", box }} },
        // Slots with names and fallbacks.
        .{ .body = "<Named>{#snippet head()}a{/snippet}</Named>", .why = "a slot with a name", .more = &.{.{ "Named.boink", "<script lang=\"roc\" component>\n</script>\n<div>{@render head()}</div>" }} },
        .{ .body = "<Fall />", .why = "fallback", .more = &.{.{ "Fall.boink", "<script lang=\"roc\" component>\n</script>\n<div>{#render children()}{:else}a{/render}</div>" }} },
        // `children` that is a prop or a definition is a value.
        .{ .body = "<Val />", .why = "a rendered value", .more = &.{.{ "Val.boink", "<script lang=\"roc\" component>\nchildren = |{}| View.text(\"a\")\n</script>\n<div>{@render children()}</div>" }} },
        // The parser's nesting across two files: a `<p>` around content with a `<p>`, and deep in a component.
        .{ .body = "<Para><p>a</p></Para>", .why = "parser", .more = &.{.{ "Para.boink", "<script lang=\"roc\" component>\n</script>\n<div><p>{@render children()}</p></div>" }} },
        .{ .body = "<Para><u>a</u></Para>", .more = &.{.{ "Para.boink", "<script lang=\"roc\" component>\n</script>\n<div><p>{@render children()}</p></div>" }} },
        .{ .body = "<p>a <Deep /></p>", .why = "parser", .more = &.{.{ "Deep.boink", "<script lang=\"roc\" component>\n</script>\n<span><div>a</div></span>" }} },
        .{ .body = "<ul><li><Deep /></li></ul>", .more = &.{.{ "Deep.boink", "<script lang=\"roc\" component>\n</script>\n<span><ul><li>a</li></ul></span>" }} },
    });
}

test "R3, R6, R8: the place, the element itself, the size" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rows = try rowsOf(a, &.{.{
        "Page.boink",
        state_n ++ "<main>{n}\n<p id=\"1\">" ++ long ++ "</p>\n<p id=\"2\">short</p>\n" ++
            "{#if open}<p id=\"3\">" ++ long ++ "</p>{/if}\n{#await go!(1)}<p id=\"4\">" ++ long ++ "</p>{/await}\n" ++
            "<div transition:fade><p id=\"5\">" ++ long ++ "</p></div>\n<select onchange={|_| n = 1}><option>" ++ long ++ "</option></select>\n" ++
            "<my-el onx={|_| n = 1}><p id=\"6\">" ++ long ++ "</p></my-el>\n<button onclick={|_| n = 1}>" ++ long ++ "</button>\n" ++
            "<p id=\"7\" class={n} onclick={|_| n = 1}>" ++ long ++ "</p>\n{#key n}<p id=\"8\">" ++ long ++ "</p>{/key}\n<script>" ++ long ++ "</script></main>",
    }}, plain_app);
    try testing.expectEqualStrings(
        \\4:1  live  <main>  `n` is state (4:8)
        \\5:1  html  <p>  about 91 bytes
        \\6:1  live  <p>  the same everywhere, but shorter than 64 bytes (6:1)
        \\7:11  live  <p>  it is in `{#if open}`: `open` is state (7:1)
        \\8:16  live  <p>  it is in `{#await}` (8:1)
        \\9:1  live  <div>  `transition:fade` looks at the children when the element mounts (9:6)
        \\10:1  live  <select>  `<select>` looks at its children when it mounts (10:1)
        \\11:1  live  <my-el>  `<my-el>` looks at its children when it mounts (11:1)
        \\12:1  live  <button>  the content of `<button>` cannot be filled later (12:1)
        \\13:1  html  <p>  about 91 bytes
        \\14:9  live  <p>  it is in `{#key n}`: `n` is state (14:1)
        \\15:1  live  <script>  the content of `<script>` cannot be filled later (15:1)
        \\
    , rows);
}

test "two components with one tag: each use is of the file that its imports name" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const badge = "<script lang=\"roc\" component>\nProps : { label : Str }\n</script>\n<p>{label} " ++ long ++ "</p>";
    const app = try testApp(a, &.{
        .{ "Page.boink", "<script lang=\"roc\">\nimport /lib/misc/Badge as Mark\nimport /lib/ui/Card\nModel : { n : Str }\n</script>\n<main>{n}<Mark label={n} /><Card /></main>" },
        .{ "lib/ui/Card.boink", "<script lang=\"roc\" component>\n</script>\n<div><Badge label=\"x\" /></div>" },
        .{ "lib/misc/Badge.boink", badge },
        .{ "lib/ui/Badge.boink", badge },
    }, plain_app);
    const found = try find(a, app);
    try expectRow(try report(a, app, found, 2, false), "lib/misc/Badge.boink:4:1  live  <p>");
    try expectRow(try report(a, app, found, 3, false), "lib/ui/Badge.boink:1:1  html  the whole file");
}

test "R7: the meet over the uses, and the content of a use" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const note: TestFile = .{ "Note.boink", "<script lang=\"roc\" component>\nProps : { label : Str }\n</script>\n<aside><p>{label} " ++ long ++ "</p><p>" ++ long ++ "</p><div>{@render children()}</div></aside>" };
    const page = struct {
        fn of(comptime body: []const u8) TestFile {
            return .{ "Page.boink", state_n ++ "<main>{n}" ++ body ++ "</main>" };
        }
    }.of;
    // One live prop at one of two uses: only what reads it stays.
    try testing.expectEqualStrings(
        \\4:8  live  <p>  `n` is state (Page.boink:4:69)
        \\4:114  html  <p>  about 91 bytes
        \\4:212  live  <div>  `n` is state (Page.boink:4:76)
        \\
    , try rowsOf(a, &.{ note, page("<Note label=\"a\">b</Note><section><b>{open}</b><Note label={n}><i>{n}</i></Note></section>") }, plain_app));
    // Two static uses, one with content: `children()` is in the static element.
    try testing.expectEqualStrings("4:1  html  <aside>  about 223 bytes\n", try rowsOf(a, &.{ note, page("<Note label=\"a\" /><Note label=\"c\"><p>b</p></Note>") }, plain_app));
    // One use in a block on state: the whole component.
    try testing.expectEqualStrings("1:1  live  the whole file  it is in `{#if open}`: `open` is state (Page.boink:4:28)\n", try rowsOf(a, &.{ note, page("<Note label=\"a\" />{#if open}<Note label=\"b\" />{/if}") }, plain_app));
    // Only static content uses it.
    try testing.expectEqualStrings("1:1  html  the whole file  not in the wasm: only static content uses it, or nothing does\n", try rowsOf(a, &.{ note, page("<section><Note label=\"a\" /></section>") }, plain_app));
    // Then the browser's copy has nothing of it, unless Roc code of the app names it.
    for ([_]bool{ true, false }, [_][]const u8{ plain_app, plain_app ++ "\nnote = Note.ops\n" }) |gone, app| {
        const files = [_]TestFile{ note, page("<section><Note label=\"a\" /></section>") };
        try testing.expectEqual(gone, try goneOf(a, &files, app));
    }
    // The content of a use whose component is live: where the component renders it decides.
    const card = "<script lang=\"roc\" component>\nBinds : { c : U64 }\n</script>\n<div>{c}{@render children()}</div>";
    const shut = "<script lang=\"roc\" component>\nBinds : { c : U64 }\n</script>\n<div>{#if c > 1}{@render children()}{/if}</div>";
    const pick = "<script lang=\"roc\" component>\nBinds : { c : U64 }\n</script>\n<div>{c}<select>{@render children()}</select></div>";
    const use = page("<Card bind:c={n}><p>" ++ long ++ "</p></Card>");
    try expectRow(try rowsOf(a, &.{ use, .{ "Card.boink", card } }, plain_app), "html  <p>  about 91 bytes");
    try expectRow(try rowsOf(a, &.{ use, .{ "Card.boink", shut } }, plain_app), "live  <p>  it is in `{#if c > 1}`: `c` is state (Card.boink:4:6)");
    try expectRow(try rowsOf(a, &.{ use, .{ "Card.boink", pick } }, plain_app), "live  <p>  `<select>` looks at its children");
    try expectRow(try rowsOf(a, &.{use}, plain_app), "live  <p>  `<Card>` is not a component of this app");
    // Through a second component.
    const mid = "<script lang=\"roc\" component>\nBinds : { c : U64 }\n</script>\n<div><Shut bind:c={c}>{@render children()}</Shut></div>";
    try expectRow(try rowsOf(a, &.{ use, .{ "Card.boink", mid }, .{ "Shut.boink", shut } }, plain_app), "live  <p>  it is in `{#if c > 1}`");
    // A snippet that the use gives.
    try expectRow(try rowsOf(a, &.{ page("<Card bind:c={n}>{#snippet head(x)}<p>" ++ long ++ "{x}</p>{/snippet}</Card>"), .{ "Card.boink", card } }, plain_app), "live  <p>  `x` is a parameter of a snippet");
}

test "a component shown by Roc code, and the shapes of app.roc" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const page: TestFile = .{ "Page.boink", state_n ++ "<main>{n}<p>" ++ long ++ "</p></main>" };
    const main = "import Page\nmain = App.{ init!, view, ops }\n";
    const Shape = struct { []const u8, bool };
    for ([_]Shape{
        .{ main ++ "view = Page.view\n", true },
        .{ main ++ "# `Page.view` is shown\nview : View(M)\nview = Page.view\nexpect Html.render(Page.view, m) == \"\"\n", true },
        .{ "import Page\nmain = App.{ init!, view: Page.view, ops }\n", true },
        .{ main ++ "view = Html.div([], [Page.view])\n", false },
        .{ main ++ "view = Page.view(w)\n", false },
        .{ main ++ "view = Page.view\nother = Html.show(Page.view)\n", false },
        .{ "import Page\nmain = wrap(App.{ init!, view, ops })\nview = Page.view\n", false },
        .{ "import Page\nimport Page as P\nmain = App.{ init!, view, ops }\nview = Page.view\n", false },
        .{ "import Page\nmain = Page.main\n", false },
        .{ "main = App.{ view: \"", false },
    }) |s| {
        const rows = try rowsOf(a, &.{page}, s[0]);
        if ((std.mem.indexOf(u8, rows, "html  <p>") != null) == s[1]) continue;
        std.debug.print("{s}\n{s}\n", .{ s[0], rows });
        return error.TestUnexpectedResult;
    }
    // Another module, a script or an expression that shows a component.
    // A text that names one does not.
    try expectRow(try rowsOf(a, &.{.{ "Page.boink", state_n ++ "<main>{n}<p>Write Page.view and Page.view. " ++ long ++ "</p></main>" }}, plain_app), "html  <p>");
    const card: TestFile = .{ "Card.boink", "<script lang=\"roc\" component>\n</script>\n<p>" ++ long ++ "</p>" };
    var app = try testApp(a, &.{ card, .{ "Page.boink", state_n ++ "<main>{n}<div>{n}<Card /></div></main>" } }, plain_app);
    try testing.expect((try find(a, app)).files[0].isStatic(@intCast(std.mem.indexOf(u8, card[1], "<p>").?)));
    app.modules = &.{"import Card\nshow = |open| if open Card.view else none\n"};
    try testing.expect((try find(a, app)).files[0].whole != null);
    try expectRow(try rowsOf(a, &.{ card, .{ "Page.boink", state_n ++ "<main>{n}<Card />{@render Card.view}</main>" } }, plain_app), "Roc code shows `Card.view`");
}

const slug_page = "<script lang=\"roc\">\npages : List({ slug : Str })\npages = [{ slug: \"a\" }]\n</script>\n";

test "R4, R5: pages, layouts and the not-found page" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const layout: TestFile = .{ "routes/Layout.boink", "<script lang=\"roc\">\nModel : { open : Bool }\n</script>\n<div>" ++
        "<nav class:x={open}><a href=\"/\" class:on={route == Index}>Home</a><a href=\"/about\" class:on={About == route}>About</a></nav>\n" ++
        "<nav><a href=\"/a\" class:on={route == Route.DocsSlug({ slug: \"a\" })}>The document a, with a title</a></nav>\n" ++
        "<nav><a class:on={route == NotFound}>" ++ long ++ "</a></nav>\n<p>{Route.href(route)}" ++ long ++ "</p>\n<nav><a class:on={route == Path}>" ++ long ++ "</a></nav>{@render children()}</div>" };
    const index: TestFile = .{ "routes/Page.boink", "<main>" ++ long ++ "{Route.href(route)}</main>" };
    const about: TestFile = .{ "routes/about/Page.boink", "<main>{nav.url}<p>" ++ long ++ "</p><p>{Router.search(nav, c)}</p></main>" };
    const doc: TestFile = .{ "routes/docs/[slug]/Page.boink", slug_page ++ "<main>{#match params.slug}{:case \"a\"}" ++ long ++ "{:case _}none{/match}</main>" };
    const lost: TestFile = .{ "routes/[...path]/Page.boink", "<main><p>{Route.href(route)}</p><p>{params.path}</p><p>" ++ long ++ "</p></main>" };
    const all = [_]TestFile{ layout, index, about, doc, lost };
    const rows = try rowsOf(a, &all, route_app);
    for ([_][]const u8{ "4:6  html  <nav>", "5:1  live  <nav>  `route`", "6:1  live  <nav>  `route`", "7:1  live  <p>  `route`", "8:1  live  <nav>  `route`" }) |x| try expectRow(rows, x);
    // Two `<a>` with a live class have a static text.
    try testing.expectEqual(@as(usize, 3), std.mem.count(u8, rows, "  html  "));
    // With the not-found page pinned: `route == X(..)` too, not for its own tag.
    var app = try testApp(a, &all, route_app);
    app.not_found_pinned = true;
    try testing.expectEqual(@as(usize, 4), std.mem.count(u8, try report(a, app, try find(a, app), 0, false), "  html  "));
    // Pages: `route` and `params` are known, `nav` is not.
    try expectRow(try rowsOf(a, &.{ index, layout, about, doc, lost }, route_app), "html  <main>");
    const ab = try rowsOf(a, &.{ about, layout, index, doc, lost }, route_app);
    try expectRow(ab, "html  <p>");
    try expectRow(ab, "live  <p>  `nav` is live: the query and the fragment");
    try expectRow(try rowsOf(a, &.{ doc, layout, index, about, lost }, route_app), "html  <main>");
    const lo = try rowsOf(a, &.{ lost, layout, index, about, doc }, route_app);
    try expectRow(lo, "live  <p>  `route` is live here");
    try expectRow(lo, "live  <p>  `params` is live here");
    try expectRow(lo, "html  <p>");
    // No `pages`: the page, the not-found page (its file is the empty shell) and the layouts above.
    const bare: TestFile = .{ "routes/docs/[slug]/Page.boink", "<main>" ++ long ++ "</main>" };
    for ([_][5]TestFile{ .{ bare, layout, index, about, lost }, .{ layout, bare, index, about, lost }, .{ lost, bare, layout, index, about } }) |ts|
        try expectRow(try rowsOf(a, &ts, route_app), "live  the whole file  it has no `pages`");
    try expectRow(try rowsOf(a, &.{ index, bare, layout, about, lost }, route_app), "html  <main>");
    // But not when that layout shows its pages in a block on state.
    const bare_shut: TestFile = .{ "routes/Layout.boink", "<script lang=\"roc\">\nModel : { open : Bool }\n</script>\n<div>{#if open}{@render children()}{/if}</div>" };
    try expectRow(try rowsOf(a, &.{ index, bare, bare_shut }, route_app), "live  the whole file  it is in `{#if open}`");
    // The router shown a second time.
    try expectRow(try rowsOf(a, &.{ index, layout }, route_app ++ "other = Html.show(Routes.view)\n"), "`app.roc` does not show `Routes.view`");
    // A guard: of the page, or of a layout above it.
    const guarded: TestFile = .{ "routes/about/Page.boink", "<script lang=\"roc\">\nguard = |_| Show\n</script>\n<main>" ++ long ++ "</main>" };
    try expectRow(try rowsOf(a, &.{ guarded, layout, index }, route_app), "live  the whole file  it has a `guard`");
    try expectRow(try rowsOf(a, &.{ layout, guarded, index }, route_app), "live  the whole file  it has a `guard`");
    const guard_layout: TestFile = .{ "routes/Layout.boink", "<script lang=\"roc\">\nguard = |_| Show\n</script>\n<div>{@render children()}</div>" };
    try expectRow(try rowsOf(a, &.{ index, guard_layout }, route_app), "live  the whole file  it has a `guard`");
    // A directory whose name starts like another is not below its layout.
    const doc_layout: TestFile = .{ "routes/doc/Layout.boink", "<div>{@render children()}<p>" ++ long ++ "</p></div>" };
    try expectRow(try rowsOf(a, &.{ doc_layout, bare, index }, route_app), "html  <p>");
    // A layout that shows its pages in a block on state, or in a `<p>`.
    const shut: TestFile = .{ "routes/Layout.boink", "<script lang=\"roc\">\nModel : { open : Bool }\n</script>\n<div>{#if open}{@render children()}{/if}</div>" };
    try expectRow(try rowsOf(a, &.{ index, shut }, route_app), "live  the whole file  it is in `{#if open}`");
    // A layout around a live page stays static beside it, and a static page in a live layout.
    const wide: TestFile = .{ "routes/Layout.boink", "<div><p>" ++ long ++ "</p>{@render children()}</div>" };
    const live_page: TestFile = .{ "routes/Page.boink", state_n ++ "<main>{n}</main>" };
    try testing.expectEqualStrings("1:1  live  <div>  the pages below the layout (1:104)\n1:6  html  <p>  about 91 bytes\n", try rowsOf(a, &.{ wide, live_page }, route_app));
    // The app does not show the router as its whole view.
    try expectRow(try rowsOf(a, &.{ index, wide }, "main = App.{ view: w }\n"), "`app.roc` does not show `Routes.view`");
}

test "titles: all go or all stay" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const index: TestFile = .{ "routes/Page.boink", "<main><boink:title>Home</boink:title>" ++ long ++ "</main>" };
    const fixed: TestFile = .{ "routes/a/Page.boink", "<main><boink:title>A</boink:title>a</main>" };
    const live: TestFile = .{ "routes/a/Page.boink", state_n ++ "<main><boink:title>{n} left</boink:title>a</main>" };
    const shut: TestFile = .{ "routes/a/Page.boink", state_n ++ "<main>{#if open}<boink:title>A</boink:title>{/if}a</main>" };
    const pkg: TestFile = .{ "routes/a/Page.boink", "<main><Card />a</main>" };
    try testing.expectEqualStrings("1:1  html  <main>  about 122 bytes\n", try rowsOf(a, &.{ index, fixed }, route_app));
    // Content with a title in it stays when the titles stay: the title is not to vanish from the wasm.
    for ([_]TestFile{ live, shut, pkg }) |x| {
        const app = try testApp(a, &.{ index, x }, route_app);
        const r = try find(a, app);
        try testing.expect(r.titles != null);
        try testing.expect(!r.files[0].isStatic(0));
    }
    // `<boink:head>` is never in the wasm and does not hold the content around it.
    try expectRow(try rowsOf(a, &.{.{ "routes/Page.boink", state_n ++ "<main><boink:head><meta name=\"d\" content={n} /></boink:head>" ++ long ++ "</main>" }}, route_app), "html  <main>");
}

test "merged cases: neighbours whose components are one static root" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const doc = "<script lang=\"roc\" component>\n</script>\n<article><p>" ++ long ++ "</p></article>";
    const docs: TestFile = .{ "Docs.boink", "<script lang=\"roc\" component>\nProps : { slug : Str }\nBinds : { c : U64 }\n</script>\n" ++
        "{#match slug}{:case \"a\"}<A />{:case \"b\"}<B />{:case \"c\"}<Live bind:c={c} />{:case \"d\"}<A />{:case \"e\"}<B />{:case \"f\"}<Div />{:case _}<A />{/match}" };
    const more = [_]TestFile{ .{ "A.boink", doc }, .{ "B.boink", doc }, .{ "Live.boink", twice }, .{ "Div.boink", "<script lang=\"roc\" component>\n</script>\n<div>" ++ long ++ "</div>" } };
    const page: TestFile = .{ "routes/[slug]/Page.boink", "<script lang=\"roc\">\nModel : { n : U64 }\npages = []\n</script>\n<main>{n}<Docs slug={params.slug} bind:c={n} /></main>" };
    const app = try testApp(a, &(.{ docs, page } ++ more), route_app);
    const r = try find(a, app);
    try testing.expectEqual(@as(usize, 2), r.files[0].merges.len);
    try testing.expectEqualDeep(Merge{ .match = r.files[0].merges[0].match, .from = 0, .to = 2, .tag = "article" }, r.files[0].merges[0]);
    try testing.expectEqualDeep(Merge{ .match = r.files[0].merges[0].match, .from = 3, .to = 5, .tag = "article" }, r.files[0].merges[1]);
    // A second use of `B` in a block on state: its root is not static any more.
    const page2: TestFile = .{ page[0], "<script lang=\"roc\">\nModel : { n : U64 }\npages = []\n</script>\n<main>{n}{#if n > 1}<B />{/if}<Docs slug={params.slug} bind:c={n} /></main>" };
    try testing.expectEqual(@as(usize, 0), (try find(a, try testApp(a, &(.{ docs, page2 } ++ more), route_app))).files[0].merges.len);
}

test "scripts in static content are noted, also in a component of it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const app = try testApp(a, &.{
        .{ "Page.boink", state_n ++ "<main>{n}<p>" ++ long ++ "<Ad /><Ad /><script>a()</script></p><div>{n}<script>b()</script></div></main>" },
        .{ "Ad.boink", "<script lang=\"roc\" component>\n</script>\n<i><script>c()</script></i>" },
    }, plain_app);
    const r = try find(a, app);
    try testing.expectEqual(@as(usize, 2), r.scripts.len);
    try testing.expectEqual(@as(u32, 1), r.scripts[0].file);
    try testing.expectEqual(@as(u32, 0), r.scripts[1].file);
}

test "a plugin's text: places in its source, and components that use each other many times" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const map = (try srcmap.parse(a, "# source Intro.md\n3 1 7 1 200\n")).?;
    var app = try testApp(a, &.{
        .{ "Intro.boink", "<script lang=\"roc\" component>\nBinds : { c : U64 }\n</script>\n<article><p>{c}</p></article>" },
        .{ "Page.boink", state_n ++ "<main><Intro bind:c={n} /></main>" },
    }, plain_app);
    const files = try a.dupe(Source, app.files);
    files[0].map = &map;
    // Line 4 of the text has no place in the map; line 3 has.
    files[0].src = "<script lang=\"roc\" component>\nBinds : { c : U64 }</script>\n<article><p>{c}</p></article>";
    app.files = files;
    try testing.expectEqualStrings("Intro.md:7:10  live  <p>  `c` is state (Intro.md:7:14)\n", try report(a, app, try find(a, app), 0, false));
    const json = try report(a, app, try find(a, app), 0, true);
    try testing.expectEqualStrings("  {\"file\":\"Intro.md\",\"line\":7,\"col\":10,\"kind\":\"live\",\"what\":\"<p>\",\"bytes\":16,\"text\":\"`c` is state (Intro.md:7:14)\"}\n", json);
    // 24 components, each with two uses of the next: read once each.
    var ts: std.ArrayList(TestFile) = .empty;
    try ts.append(a, .{ "Page.boink", state_n ++ "<main>{n}<div><C0 /></div></main>" });
    for (0..24) |i| try ts.append(a, .{ try std.fmt.allocPrint(a, "C{d}.boink", .{i}), if (i == 23) "<script lang=\"roc\" component>\n</script>\n<i>" ++ long ++ "</i>" else try std.fmt.allocPrint(a, "<script lang=\"roc\" component>\n</script>\n<div><C{d} /><C{d} /></div>", .{ i + 1, i + 1 }) });
    try expectRow(try rowsOf(a, ts.items, plain_app), "html  <div>");
}

test "the build summary: the text in the wasm, and the files with much of it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const text: []const u8 = &@as([5500]u8, @splat('x'));
    const app = try testApp(a, &.{
        .{ "Page.boink", try std.mem.concat(a, u8, &.{ "<script lang=\"roc\">\nModel : { n : U64, open : Bool }\n</script>\n<main><b>{n}</b><p>", text, "</p>\n{#if open}\n<article>", text, "</article>{/if}<Big n={n} /></main>" }) },
        .{ "Big.boink", try std.mem.concat(a, u8, &.{ "<script lang=\"roc\" component>\nProps : { n : U64 }\n</script>\n<div>", text, "{n}</div>" }) },
        .{ "Unused.boink", try std.mem.concat(a, u8, &.{ "<script lang=\"roc\" component>\n</script>\n<div>", text, "</div>" }) },
    }, plain_app);
    try testing.expectEqualStrings(
        "wasm: 82 kB gzip; 11 kB of 22 kB of text is in it\n" ++
            "    6 kB  Page.boink  the <article> at 6:1: it is in `{#if open}`: `open` is state (5:1)\n" ++
            "    6 kB  Big.boink   the <div> at 4:1: `n` is state (Page.boink:6:5533)\n",
        try summary(a, app, try find(a, app), 82_345),
    );
}

test "a merged case needs a static root in each component: one that Roc code shows has none" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const doc = "<script lang=\"roc\" component>\n</script>\n<article>" ++ long ++ "</article>";
    const page = "<script lang=\"roc\">\nimport A\nimport B\nimport C\nModel : { n : U64 }\nkind : Str\nkind = \"a\"\n</script>\n<main>{#match kind}{:case \"a\"}<A />{:case \"b\"}<B />{:case _}<p>{n}</p>{/match}</main>";
    const ts = [_]TestFile{ .{ "Page.boink", page }, .{ "A.boink", doc }, .{ "B.boink", doc } };
    const app = try testApp(a, &ts, plain_app);
    try testing.expectEqual(@as(usize, 1), (try find(a, app)).files[0].merges.len);
    var other = app;
    other.modules = &.{"import B\n\nother = B.view\n"};
    try testing.expectEqual(@as(usize, 0), (try find(a, other)).files[0].merges.len);
}
