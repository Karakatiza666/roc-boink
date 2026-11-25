//! The frontend schema (docs/BOINK_SCHEMA.md 4, step D2): the vocabulary of a frontend as
//! data. The parser knows the grammar only; gen and the language server read the element,
//! attribute, directive, event and subscription names from here.
//!
//! The `.zon` files live next to their Roc packages (`packages/core/boink.zon`,
//! `packages/html/boink.zon`). build.zig gives each to boink as a module, so boink embeds
//! them at build time (decision O3); `include` is resolved here, at comptime.

const std = @import("std");

/// The payload of a two-way binding: the hole's wrapper and the handler's statement.
pub const Payload = enum {
    text, // `boink_str(e)`, `p = event`
    flag, // `boink_flag(e)`, `p = event == "true"`
};

/// `bind:<name>={p}`: a hole of kind `hole` and a handler on `event`.
pub const Bind = struct {
    name: []const u8,
    hole: u8,
    event: []const u8,
    payload: Payload,
    doc: []const u8 = "",
};

/// What a directive prefix does. `hole` is the generic form; the others are compiler
/// hooks that the schema switches on and names (docs/BOINK_SCHEMA.md 3, the rule).
pub const Form = enum {
    hole, // `style:x={e}`: one hole of kind `hole`, the value wrapped in `wrap`
    bind, // `bind:x={p}`: the `bind` table
    class_join, // `class:x={c}`: joins with the plain attribute `attr` into one hole
};

pub const Directive = struct {
    prefix: []const u8,
    form: Form,
    hole: u8 = 0, // hole form: the hole kind
    wrap: []const u8 = "", // hole form: `boink_str` or `boink_flag`
    attr: []const u8 = "", // class_join form: the plain attribute it joins with
    doc: []const u8 = "",
};

/// The kinds of the holes of plain attributes with an expression.
pub const Holes = struct {
    attr: u8 = 0, // any attribute (`boink_str`), and the joined class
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
    doc: []const u8 = "",
};

pub const Schema = struct {
    name: []const u8,
    platforms: []const []const u8 = &.{},
    include: []const []const u8 = &.{},
    void_elements: []const []const u8 = &.{},
    /// Elements whose text keeps its white space (`pre`).
    raw_text: []const []const u8 = &.{},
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

    pub fn isVoid(s: *const Schema, tag: []const u8) bool {
        return has(s.void_elements, tag);
    }
    pub fn isRawText(s: *const Schema, tag: []const u8) bool {
        return has(s.raw_text, tag);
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
    /// The `class_join` directive, if the schema has one.
    pub fn classJoin(s: *const Schema) ?*const Directive {
        for (s.directives) |*d| if (d.form == .class_join) return d;
        return null;
    }
    pub fn bindOf(s: *const Schema, name: []const u8) ?*const Bind {
        for (s.bind) |*b| if (eql(b.name, name)) return b;
        return null;
    }
    pub fn sub(s: *const Schema, kind: []const u8) ?*const Sub {
        for (s.subs) |*x| if (eql(x.kind, kind)) return x;
        return null;
    }
};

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
        r.flag_attrs = f.flag_attrs ++ r.flag_attrs;
        r.live_value = f.live_value ++ r.live_value;
        r.events = f.events ++ r.events;
        r.bind = f.bind ++ r.bind;
        r.directives = f.directives ++ r.directives;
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
        if (d.form == .hole and !eql(d.wrap, "boink_str") and !eql(d.wrap, "boink_flag")) @compileError("boink schema `" ++ s.name ++ "`: `" ++ d.prefix ++ ":` wraps in `boink_str` or `boink_flag`");
    }
    for (r.subs, 0..) |x, i| for (r.subs[0..i]) |y| {
        if (eql(x.kind, y.kind)) @compileError("boink schema `" ++ s.name ++ "`: two subscriptions `" ++ x.kind ++ "`");
        if (x.order == y.order) @compileError("boink schema `" ++ s.name ++ "`: `" ++ x.kind ++ "` and `" ++ y.kind ++ "` have the same order");
    };
    for (r.bind, 0..) |b, i| for (r.bind[0..i]) |c| if (eql(b.name, c.name)) @compileError("boink schema `" ++ s.name ++ "`: two `bind:" ++ b.name ++ "`");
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
    try std.testing.expect(s.isFlag("checked") and s.isFlag("inert") and !s.isFlag("value"));
    try std.testing.expect(s.isLive("input", "value") and s.isLive("select", "value") and !s.isLive("div", "value"));
    try std.testing.expect(s.isPass("xlink") and s.isPass("xmlns") and !s.isPass("fade"));
    try std.testing.expectEqual(@as(u8, 11), s.holes.attr);
    try std.testing.expectEqual(@as(u8, 12), s.holes.live);
    try std.testing.expectEqual(@as(u8, 13), s.holes.flag);
    const st = s.directive("style").?;
    try std.testing.expect(st.form == .hole and st.hole == 14 and eql(st.wrap, "boink_str"));
    try std.testing.expect(s.directive("bind").?.form == .bind);
    try std.testing.expect(eql(s.classJoin().?.attr, "class"));
    try std.testing.expect(s.directive("fade") == null and s.directive("xlink") == null);
    const v = s.bindOf("value").?;
    try std.testing.expect(v.hole == 12 and eql(v.event, "input") and v.payload == .text);
    const c = s.bindOf("checked").?;
    try std.testing.expect(c.hole == 13 and eql(c.event, "change") and c.payload == .flag);
    try std.testing.expect(s.bindOf("group") == null);
    try std.testing.expectEqual(@as(usize, 9), s.events.len);
}

test "schema: the subscriptions, core and html, in their order" {
    var kinds: [6][]const u8 = undefined;
    for (html.subs, 0..) |x, k| kinds[k] = x.kind;
    try std.testing.expectEqual(@as(usize, 6), html.subs.len);
    const want = [_][]const u8{ "port", "every", "window", "url", "task", "media" };
    for (want, kinds) |w, k| try std.testing.expectEqualStrings(w, k);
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
}

test "schema: listText" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    try std.testing.expectEqualStrings("`a:`, `b:` and `c:`", try listText(arena.allocator(), &.{ "a", "b", "c" }, "", ":"));
    try std.testing.expectEqualStrings("`<x>`", try listText(arena.allocator(), &.{"x"}, "<", ">"));
}
