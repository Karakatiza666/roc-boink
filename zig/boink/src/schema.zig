//! The frontend schema (docs/BOINK_SCHEMA.md 4, step D2): the vocabulary of a frontend as
//! data. The parser knows the grammar only; gen and the language server read the element,
//! attribute, directive, event and subscription names from here.
//!
//! The `.zon` files live next to their Roc packages (`packages/core/boink.zon`,
//! `packages/html/boink.zon`). build.zig gives each to boink as a module, so boink embeds
//! them at build time (decision O3); `include` is resolved here, at comptime.

const std = @import("std");

/// `bind:<name>={p}` on an element: a hole and a handler (docs/BOINK_SCHEMA.md 16). `bind:`
/// is part of the reactivity system (it reads and writes `p`), so its form is built into gen;
/// the table is schema data. An entry with a `tag` is for that element only and wins over
/// the entry without a tag (DVUI: `bind:value` on `slider` sends `change` with an F64).
pub const Bind = struct {
    name: []const u8,
    /// The element; empty: any element.
    tag: []const u8 = "",
    hole: u8,
    /// The hole's Roc expression; `{value}` is the bound path: `boink_str({value})`,
    /// `boink_flag({value})`.
    value: []const u8 = "boink_str({value})",
    event: []const u8,
    /// What the handler writes to the path: a Roc expression of the event text `{ev}` (as
    /// `Sub.value`): `{ev} == "true"`, `F64.from_str({ev}) ?? 0`. Empty: the text itself.
    decode: []const u8 = "",
    doc: []const u8 = "",
};

/// What a directive prefix does. `bind` is the built-in reactive form (a hole and a handler);
/// `hole` and `static` are generic forms whose lowering is all schema data
/// (docs/BOINK_SCHEMA.md 3, the rule, and 16).
pub const Form = enum {
    /// `style:x={e}`, `class:x={c}`: one hole of kind `hole`, attribute `name`, Roc
    /// expression `value`. With `join`, the holes of one element with the same attribute
    /// name and the plain attribute of that name are one hole, the parts joined by spaces.
    hole,
    bind, // `bind:x={p}`: the `bind` table (built in: reactivity)
    /// `in:css|global={v}`: a static attribute from a Roc call, `call(arg(v).method())`
    /// (docs/BOINK_SCHEMA.md 2.3 and 12). The value must not read the model (O4).
    static,
};

/// A modifier of a `static` directive: `|global` adds `.global()`; no method: nothing.
pub const Mod = struct {
    name: []const u8,
    method: []const u8 = "",
    doc: []const u8 = "",
};

/// A known arg of a `static` directive (`css` of `in:css`), for the language server. The
/// arg is a Roc name: `roc check` finds a wrong one, so the list does not limit it.
pub const Arg = struct { name: []const u8, doc: []const u8 = "" };
pub const ArgSet = struct { name: []const u8, args: []const Arg = &.{} };

/// Where a `static` directive may stand. `any`: on any element (not on a component or a
/// `<boink:*>` node). `each_item_root` (D5, `animate:`): only on the root element of a keyed
/// `{#each}` item, the one element of the item's body; elsewhere it is a boink error.
pub const Place = enum { any, each_item_root };

pub const Directive = struct {
    prefix: []const u8,
    form: Form,
    hole: u8 = 0, // hole form: the hole kind
    /// hole form: the attribute name; `{arg}` is the arg (`style:color` gives `color`).
    name: []const u8 = "{arg}",
    /// hole form: the Roc expression of the hole; `{value}` is the attribute's expression
    /// (mapped to the `.boink` text), `{arg}` the arg: `if ({value}) "{arg}" else ""`.
    value: []const u8 = "boink_str({value})",
    /// hole form: join with the other parts of the same attribute name (`class`).
    join: bool = false,
    /// static form: the Roc function `T -> Attr(s)` (`Anim.intro`); it must give `Static`.
    call: []const u8 = "",
    /// static form: the Roc expression of `T`, `{arg}` the arg of the attribute name
    /// (`Anim.{arg}`), applied to the value, or to `{}` when there is none.
    arg: []const u8 = "",
    /// static form: the module the generated code imports for `call` (`core.Anim`).
    module: []const u8 = "",
    /// static form: the name of the `arg_sets` entry the language server completes.
    arg_set: []const u8 = "",
    mods: []const Mod = &.{},
    place: Place = .any,
    doc: []const u8 = "",

    pub fn mod(d: *const Directive, name: []const u8) ?*const Mod {
        for (d.mods) |*m| if (eql(m.name, name)) return m;
        return null;
    }
};

/// The kinds of the holes of plain attributes with an expression.
pub const Holes = struct {
    attr: u8 = 0, // any attribute (`boink_str`)
    live: u8 = 0, // a `live_value` attribute (`boink_str`)
    flag: u8 = 0, // a `flag_attrs` attribute (`boink_flag`)
};

pub const Live = struct { tag: []const u8, attr: []const u8 };

pub const Check = enum { any, int, words };
pub const Word = struct { name: []const u8, values: []const []const u8 };

/// `<boink:<kind> arg="..." on={...} />`: a `Sub(kind, arg, On)`.
pub const Sub = struct {
    kind: []const u8,
    /// The place of the kind in lists (completion, messages); the included and the own
    /// entries are sorted by it.
    order: u8,
    arg: ?[]const u8 = null, // the attribute that gives the argument (`name`, `ms`)
    check: Check = .any,
    unit: []const u8 = "", // int: the unit in the message
    words: []const Word = &.{}, // words: the values, the default last
    /// The event the handler gets: the argument (a port name, a window event), or the kind.
    event: enum { kind, arg } = .kind,
    /// The built-in task node (`key={e}`, a `Ctx` handler, the argument is optional).
    task: bool = false,
    /// The handler's `event`: a Roc expression of the event text `{ev}` (A9, `<boink:frame>`:
    /// `F64.from_str({ev}) ?? 0`, the time in ms); empty: the text itself.
    value: []const u8 = "",
    /// The type of `event`, for the language server.
    value_type: []const u8 = "Str",
    doc: []const u8 = "",
};

pub const Schema = struct {
    name: []const u8,
    platforms: []const []const u8 = &.{},
    include: []const []const u8 = &.{},
    void_elements: []const []const u8 = &.{},
    /// Elements whose text keeps its white space (`pre`).
    raw_text: []const []const u8 = &.{},
    /// Elements whose contents are raw text (`style`): no holes, no markup, no entities, up
    /// to the end tag; the text goes through verbatim.
    raw_content: []const []const u8 = &.{},
    holes: Holes = .{},
    flag_attrs: []const []const u8 = &.{},
    live_value: []const Live = &.{},
    /// The `on<ev>` events the language server completes (any lower-case name compiles).
    events: []const []const u8 = &.{},
    bind: []const Bind = &.{},
    directives: []const Directive = &.{},
    /// Prefixes that stay plain attributes (`xlink:href`); any other unknown prefix is an error.
    pass_prefixes: []const []const u8 = &.{},
    subs: []const Sub = &.{},
    /// The known args of `static` directives, by set (`arg_set`).
    arg_sets: []const ArgSet = &.{},

    pub fn isVoid(s: *const Schema, tag: []const u8) bool {
        return has(s.void_elements, tag);
    }
    pub fn isRawText(s: *const Schema, tag: []const u8) bool {
        return has(s.raw_text, tag);
    }
    pub fn isRawContent(s: *const Schema, tag: []const u8) bool {
        return has(s.raw_content, tag);
    }
    pub fn isFlag(s: *const Schema, attr: []const u8) bool {
        return has(s.flag_attrs, attr);
    }
    pub fn isLive(s: *const Schema, tag: []const u8, attr: []const u8) bool {
        for (s.live_value) |l| if (eql(l.tag, tag) and eql(l.attr, attr)) return true;
        return false;
    }
    pub fn isPass(s: *const Schema, prefix: []const u8) bool {
        return has(s.pass_prefixes, prefix);
    }
    pub fn directive(s: *const Schema, prefix: []const u8) ?*const Directive {
        for (s.directives) |*d| if (eql(d.prefix, prefix)) return d;
        return null;
    }
    /// The `bind:` entry of `name` on `tag`: the entry for the tag, else the one for any element.
    pub fn bindOf(s: *const Schema, tag: []const u8, name: []const u8) ?*const Bind {
        var any: ?*const Bind = null;
        for (s.bind) |*b| if (eql(b.name, name)) {
            if (eql(b.tag, tag)) return b;
            if (b.tag.len == 0) any = b;
        };
        return any;
    }
    pub fn sub(s: *const Schema, kind: []const u8) ?*const Sub {
        for (s.subs) |*x| if (eql(x.kind, kind)) return x;
        return null;
    }
    /// The known args of a `static` directive (empty when it names no set).
    pub fn argsOf(s: *const Schema, d: *const Directive) []const Arg {
        for (s.arg_sets) |x| if (eql(x.name, d.arg_set)) return x.args;
        return &.{};
    }
};

/// `pattern` with `{arg}` replaced by `arg`: the text before, and after, the arg.
pub fn splitArg(pattern: []const u8) struct { pre: []const u8, post: []const u8 } {
    const k = std.mem.indexOf(u8, pattern, "{arg}") orelse return .{ .pre = pattern, .post = "" };
    return .{ .pre = pattern[0..k], .post = pattern[k + "{arg}".len ..] };
}

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

fn has(list: []const []const u8, name: []const u8) bool {
    for (list) |x| if (eql(x, name)) return true;
    return false;
}

// ---- the schemas of this repository ----

const core_file: Schema = @import("core_boink");
const html_file: Schema = @import("html_boink");

/// The schemas that an `include` can name.
const files = [_]struct { name: []const u8, s: Schema }{
    .{ .name = "core", .s = core_file },
    .{ .name = "html", .s = html_file },
};

/// The core schema, alone (every frontend includes it).
pub const core: Schema = resolve(core_file);
/// The HTML schema with core.
pub const html: Schema = resolve(html_file);

/// The schema of the target. T6 adds target selection; today there is one frontend.
pub const current: *const Schema = &html;

/// `s` with its includes: the lists of the included schemas first, then its own; the
/// subscriptions sorted by `order`. Duplicate names are a compile error.
pub fn resolve(comptime s: Schema) Schema {
    @setEvalBranchQuota(100_000);
    var r = s;
    r.include = &.{};
    for (s.include) |inc| {
        const f = for (files) |x| {
            if (eql(x.name, inc)) break resolve(x.s);
        } else @compileError("boink schema `" ++ s.name ++ "`: no schema `" ++ inc ++ "` to include");
        r.void_elements = f.void_elements ++ r.void_elements;
        r.raw_text = f.raw_text ++ r.raw_text;
        r.raw_content = f.raw_content ++ r.raw_content;
        r.flag_attrs = f.flag_attrs ++ r.flag_attrs;
        r.live_value = f.live_value ++ r.live_value;
        r.events = f.events ++ r.events;
        r.bind = f.bind ++ r.bind;
        // A frontend's own directives first, then the included (core) ones: the order of
        // messages and completion.
        r.directives = r.directives ++ f.directives;
        r.arg_sets = f.arg_sets ++ r.arg_sets;
        r.pass_prefixes = f.pass_prefixes ++ r.pass_prefixes;
        r.subs = f.subs ++ r.subs;
        if (r.holes.attr == 0) r.holes.attr = f.holes.attr;
        if (r.holes.live == 0) r.holes.live = f.holes.live;
        if (r.holes.flag == 0) r.holes.flag = f.holes.flag;
    }
    var subs: [r.subs.len]Sub = r.subs[0..r.subs.len].*;
    std.mem.sort(Sub, &subs, {}, struct {
        fn lt(_: void, a: Sub, b: Sub) bool {
            return a.order < b.order;
        }
    }.lt);
    const sorted = subs;
    r.subs = &sorted;
    for (r.directives, 0..) |d, i| {
        for (r.directives[0..i]) |e| if (eql(d.prefix, e.prefix)) @compileError("boink schema `" ++ s.name ++ "`: two directives `" ++ d.prefix ++ ":`");
        if (has(r.pass_prefixes, d.prefix)) @compileError("boink schema `" ++ s.name ++ "`: `" ++ d.prefix ++ ":` is a directive and a pass prefix");
        if (d.form == .hole and std.mem.count(u8, d.value, "{value}") != 1) @compileError("boink schema `" ++ s.name ++ "`: the `value` of `" ++ d.prefix ++ ":` needs `{value}` one time");
        if (d.form == .static) {
            if (d.call.len == 0) @compileError("boink schema `" ++ s.name ++ "`: `" ++ d.prefix ++ ":` needs a `call`");
            if (std.mem.indexOf(u8, d.arg, "{arg}") == null) @compileError("boink schema `" ++ s.name ++ "`: the `arg` of `" ++ d.prefix ++ ":` needs `{arg}`");
            if (d.arg_set.len > 0) for (r.arg_sets) |x| {
                if (eql(x.name, d.arg_set)) break;
            } else @compileError("boink schema `" ++ s.name ++ "`: no arg set `" ++ d.arg_set ++ "`");
            for (d.mods, 0..) |m, k| for (d.mods[0..k]) |n| if (eql(m.name, n.name)) @compileError("boink schema `" ++ s.name ++ "`: two modifiers `|" ++ m.name ++ "` of `" ++ d.prefix ++ ":`");
        } else if (d.mods.len > 0 or d.call.len > 0) @compileError("boink schema `" ++ s.name ++ "`: only a `static` directive has `call` and `mods`");
    }
    for (r.directives) |d| if (d.join and d.form != .hole) @compileError("boink schema `" ++ s.name ++ "`: only a `hole` directive has `join`");
    for (r.subs, 0..) |x, i| for (r.subs[0..i]) |y| {
        if (eql(x.kind, y.kind)) @compileError("boink schema `" ++ s.name ++ "`: two subscriptions `" ++ x.kind ++ "`");
        if (x.order == y.order) @compileError("boink schema `" ++ s.name ++ "`: `" ++ x.kind ++ "` and `" ++ y.kind ++ "` have the same order");
    };
    for (r.bind, 0..) |b, i| {
        for (r.bind[0..i]) |c| if (eql(b.name, c.name) and eql(b.tag, c.tag)) @compileError("boink schema `" ++ s.name ++ "`: two `bind:" ++ b.name ++ "` for `" ++ b.tag ++ "`");
        if (std.mem.count(u8, b.value, "{value}") != 1) @compileError("boink schema `" ++ s.name ++ "`: the `value` of `bind:" ++ b.name ++ "` needs `{value}` one time");
    }
    return r;
}

/// `a`, `b` and `c`: the names of a list for a message, each in backticks with `pre` and `post`.
pub fn listText(a: std.mem.Allocator, names: []const []const u8, pre: []const u8, post: []const u8) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    for (names, 0..) |n, k| try o.print(a, "{s}`{s}{s}{s}`", .{ if (k == 0) "" else if (k + 1 == names.len) " and " else ", ", pre, n, post });
    return o.items;
}

// ---- tests ----

test "schema: html includes core; the lookups" {
    const s = &html;
    try std.testing.expect(s.isVoid("br") and s.isVoid("input") and !s.isVoid("div"));
    try std.testing.expect(s.isRawText("pre") and s.isRawText("textarea") and !s.isRawText("p"));
    try std.testing.expect(s.isRawContent("style") and s.isRawContent("script") and !s.isRawContent("pre"));
    try std.testing.expect(s.isFlag("checked") and s.isFlag("inert") and !s.isFlag("value"));
    try std.testing.expect(s.isLive("input", "value") and s.isLive("select", "value") and !s.isLive("div", "value"));
    try std.testing.expect(s.isPass("xlink") and s.isPass("xmlns") and !s.isPass("fade"));
    try std.testing.expectEqual(@as(u8, 11), s.holes.attr);
    try std.testing.expectEqual(@as(u8, 12), s.holes.live);
    try std.testing.expectEqual(@as(u8, 13), s.holes.flag);
    const st = s.directive("style").?;
    try std.testing.expect(st.form == .hole and st.hole == 14 and !st.join);
    try std.testing.expectEqualStrings("{arg}", st.name);
    try std.testing.expectEqualStrings("boink_str({value})", st.value);
    try std.testing.expect(s.directive("bind").?.form == .bind);
    // `class:` is a hole entry (16): attribute `class`, joined, kind 11.
    const cl = s.directive("class").?;
    try std.testing.expect(cl.form == .hole and cl.join and cl.hole == 11);
    try std.testing.expectEqualStrings("class", cl.name);
    try std.testing.expectEqualStrings("if ({value}) \"{arg}\" else \"\"", cl.value);
    try std.testing.expect(s.directive("fade") == null and s.directive("xlink") == null);
    const v = s.bindOf("input", "value").?;
    try std.testing.expect(v.hole == 12 and eql(v.event, "input") and eql(v.value, "boink_str({value})") and v.decode.len == 0);
    const c = s.bindOf("input", "checked").?;
    try std.testing.expect(c.hole == 13 and eql(c.event, "change") and eql(c.value, "boink_flag({value})"));
    try std.testing.expectEqualStrings("{ev} == \"true\"", c.decode);
    try std.testing.expect(s.bindOf("input", "group") == null);
    try std.testing.expectEqual(@as(usize, 9), s.events.len);
}

test "schema: the subscriptions, core and html, in their order" {
    // By label, in the order of the schema; the list can grow (A9: `frame`).
    const want = [_][]const u8{ "port", "every", "window", "url", "task", "media", "frame" };
    var k: usize = 0;
    for (html.subs) |x| if (k < want.len and eql(x.kind, want[k])) {
        k += 1;
    };
    try std.testing.expectEqual(want.len, k);
    // core alone: no HTML kind, no HTML element.
    try std.testing.expectEqual(@as(usize, 3), core.subs.len);
    try std.testing.expect(core.sub("window") == null and core.sub("task").?.task);
    try std.testing.expect(!core.isVoid("br") and core.directive("style") == null);
    const every = html.sub("every").?;
    try std.testing.expect(every.check == .int and eql(every.arg.?, "ms") and eql(every.unit, "milliseconds"));
    try std.testing.expect(html.sub("port").?.event == .arg and html.sub("url").?.arg == null);
    const media = html.sub("media").?;
    try std.testing.expect(media.check == .words and eql(media.words[0].name, "prefers-color-scheme"));
    try std.testing.expectEqualStrings("light", media.words[0].values[1]);
    // A9: the frame clock; its `event` is the time in ms, an F64 (not in core: an HTML host's).
    const frame = html.sub("frame").?;
    try std.testing.expect(frame.arg == null and frame.event == .kind and core.sub("frame") == null);
    try std.testing.expectEqualStrings("F64.from_str({ev}) ?? 0", frame.value);
    try std.testing.expectEqualStrings("F64", frame.value_type);
    try std.testing.expectEqualStrings("", every.value);
    try std.testing.expectEqualStrings("Str", every.value_type);
}

test "schema: the static directives of core (D3), in every frontend" {
    const want = [_][3][]const u8{ .{ "transition", "Anim.transition", "" }, .{ "in", "Anim.intro", "" }, .{ "out", "Anim.outro", "" } };
    for ([_]*const Schema{ &core, &html }) |s| for (want) |w| {
        const d = s.directive(w[0]).?;
        try std.testing.expect(d.form == .static and d.place == .any);
        try std.testing.expectEqualStrings(w[1], d.call);
        try std.testing.expectEqualStrings("Anim.{arg}", d.arg);
        try std.testing.expectEqualStrings("core.Anim", d.module);
        try std.testing.expectEqualStrings("global", d.mod("global").?.method);
        try std.testing.expectEqualStrings("", d.mod("local").?.method);
        try std.testing.expect(d.mod("quiet") == null);
        try std.testing.expectEqualStrings("css", s.argsOf(d)[0].name);
    };
    // `animate:` (D5): only on the root element of a keyed each item; `|always`, no `|global`.
    const an = html.directive("animate").?;
    try std.testing.expect(an.form == .static and an.place == .each_item_root);
    try std.testing.expectEqualStrings("Anim.animate", an.call);
    try std.testing.expectEqualStrings("always", an.mod("always").?.method);
    try std.testing.expect(an.mod("global") == null);
    try std.testing.expectEqualStrings("flip", html.argsOf(an)[0].name);
    // The frontend's own directives first, then core's (checked by name: a new core entry
    // goes after these).
    const order = [_][]const u8{ "bind", "class", "style", "transition", "in", "out", "animate" };
    var last: usize = 0;
    for (order) |w| {
        const k = for (html.directives, 0..) |d, k| {
            if (eql(d.prefix, w)) break k;
        } else return error.MissingDirective;
        try std.testing.expect(k >= last);
        last = k;
    }
    const parts = splitArg("Anim.{arg}");
    try std.testing.expectEqualStrings("Anim.", parts.pre);
    try std.testing.expectEqualStrings("", parts.post);
}

test "schema: bind entries by tag (DVUI: `slider` sends `change` with an F64)" {
    const t: Schema = comptime resolve(.{
        .name = "test",
        .bind = &.{
            .{ .name = "value", .hole = 12, .event = "input" },
            .{ .name = "value", .tag = "slider", .hole = 12, .event = "change", .decode = "F64.from_str({ev}) ?? 0" },
            .{ .name = "selected", .hole = 12, .event = "change" },
        },
    });
    try std.testing.expectEqualStrings("input", t.bindOf("text_input", "value").?.event);
    const sl = t.bindOf("slider", "value").?;
    try std.testing.expectEqualStrings("change", sl.event);
    try std.testing.expectEqualStrings("F64.from_str({ev}) ?? 0", sl.decode);
    try std.testing.expectEqualStrings("boink_str({value})", t.bindOf("select", "selected").?.value);
    try std.testing.expect(t.bindOf("slider", "checked") == null);
}

test "schema: listText" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    try std.testing.expectEqualStrings("`a:`, `b:` and `c:`", try listText(arena.allocator(), &.{ "a", "b", "c" }, "", ":"));
    try std.testing.expectEqualStrings("`<x>`", try listText(arena.allocator(), &.{"x"}, "<", ">"));
}
