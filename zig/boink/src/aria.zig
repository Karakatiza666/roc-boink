//! KT5: a static check of the ARIA attributes of the html schema (docs/TEMPLATES_DESIGN.md
//! 7), from the `aria` tables of `packages/html/boink.zon` (WAI-ARIA 1.2), so DVUI and macOS
//! have none. All three are warnings: a template that compiles stays a template that
//! compiles.
//!
//! | Title | Rule |
//! |---|---|
//! | UNKNOWN ROLE | a word of a static `role` that is not a WAI-ARIA 1.2 role, or is abstract |
//! | ARIA ATTRIBUTE | an `aria-*` name that is no state or property; with a static role, one that the role does not support or prohibits |
//! | ARIA ID | a word of a static id reference (`aria-labelledby`, ...) that no element of the template has as its `id` |
//!
//! The role of an element is its first known word of `role`; implicit roles (`button` of
//! `<button>`) are not computed, so an element with no static `role` gets only the name
//! check. Ids are KT4's (`scope.templateIds`): an open template (a dynamic id, a plain view,
//! a component template) checks no reference, and a reference from a hole is not checked.

const std = @import("std");
const parse = @import("parse.zig");
const schemam = @import("schema.zig");
const scopem = @import("scope.zig");
const gen = @import("gen.zig");
const Allocator = std.mem.Allocator;

pub const Warning = struct {
    start: u32,
    end: u32,
    title: []const u8,
    message: []const u8,
};

const ignored = "so assistive technology ignores it";

const Walk = struct {
    a: Allocator,
    ar: *const schemam.Aria,
    src: []const u8,
    ids: scopem.TemplateIds,
    out: std.ArrayList(Warning) = .empty,

    fn warn(w: *Walk, start: u32, end: u32, title: []const u8, comptime fmt: []const u8, args: anytype) !void {
        try w.out.append(w.a, .{ .start = start, .end = end, .title = title, .message = try std.fmt.allocPrint(w.a, fmt, args) });
    }

    fn nodes(w: *Walk, ns: []const parse.Node) Allocator.Error!void {
        for (ns) |*n| switch (n.*) {
            .element => |*el| {
                const tag = el.tag.text(w.src);
                if (!scopem.isComponentTag(tag) and !std.mem.startsWith(u8, tag, "boink:")) try w.element(el);
                try w.nodes(el.kids);
            },
            .if_ => |x| {
                for (x.arms) |arm| try w.nodes(arm.body);
                if (x.else_) |e| try w.nodes(e);
            },
            .each => |x| {
                try w.nodes(x.body);
                if (x.else_) |e| try w.nodes(e);
            },
            .key => |x| try w.nodes(x.body),
            .snippet => |x| try w.nodes(x.body),
            .await_ => |x| {
                try w.nodes(x.pending);
                if (x.then_) |pt| try w.nodes(pt.body);
                if (x.catch_) |pt| try w.nodes(pt.body);
            },
            .match_ => |x| for (x.cases) |cs| try w.nodes(cs.body),
            .text, .expr, .const_, .render => {},
        };
    }

    fn element(w: *Walk, el: *const parse.Element) !void {
        // The role: the first known word of a static `role`.
        var role: ?*const schemam.AriaRole = null;
        var role_text: []const u8 = "";
        for (el.attrs) |at| {
            if (at.form != .plain or !std.ascii.eqlIgnoreCase(at.name.text(w.src), "role")) continue;
            const t = switch (at.value) {
                .text => |t| t,
                else => continue,
            };
            role_text = t.text(w.src);
            var it = std.mem.tokenizeAny(u8, role_text, " \t\r\n\x0c");
            while (it.next()) |word| {
                const pos: u32 = t.start + @as(u32, @intCast(it.index - word.len));
                const end: u32 = pos + @as(u32, @intCast(word.len));
                const low = try lower(w.a, word);
                if (w.ar.role(low)) |r| {
                    if (role == null) role = r;
                    continue;
                }
                if (w.ar.isModule(low)) continue;
                if (has(w.ar.abstract, low)) {
                    try w.warn(pos, end, "UNKNOWN ROLE", "`role=\"{s}\"`: `{s}` is an abstract WAI-ARIA role, for the specification only, {s}. Use one of its concrete roles.", .{ role_text, word, ignored });
                } else {
                    try w.warn(pos, end, "UNKNOWN ROLE", "`role=\"{s}\"`: `{s}` is not a WAI-ARIA 1.2 role, {s}.{s}", .{ role_text, word, ignored, try gen.didYouMean(w.a, try w.roleNames(), low, "", "") });
                }
            }
        }
        for (el.attrs) |at| {
            if (at.form != .plain) continue;
            const name = at.name.text(w.src);
            if (name.len < 5 or !std.ascii.eqlIgnoreCase(name[0..5], "aria-")) continue;
            const low = try lower(w.a, name);
            if (!w.ar.known(low)) {
                try w.warn(at.name.start, at.name.end, "ARIA ATTRIBUTE", "`{s}` is not a WAI-ARIA 1.2 state or property, {s}.{s}", .{ name, ignored, try gen.didYouMean(w.a, try w.attrNames(), low, "", "") });
                continue;
            }
            if (role) |r| {
                if (has(r.prohibited, low)) {
                    try w.warn(at.name.start, at.name.end, "ARIA ATTRIBUTE", "`{s}` on `role=\"{s}\"`: WAI-ARIA 1.2 prohibits it on the role `{s}`, {s}. Give the text in the content, or use a role that takes a name.", .{ name, role_text, r.name, ignored });
                } else if (!has(w.ar.globals, low) and !has(w.ar.unchecked, low) and !has(r.attrs, low)) {
                    const own = if (r.attrs.len == 0) try std.fmt.allocPrint(w.a, "`{s}` has only the global ones", .{r.name}) else try std.fmt.allocPrint(w.a, "the states and properties of `{s}`, besides the global ones, are {s}", .{ r.name, try schemam.listText(w.a, r.attrs, "", "") });
                    try w.warn(at.name.start, at.name.end, "ARIA ATTRIBUTE", "`{s}` on `role=\"{s}\"`: the role `{s}` does not support it, {s}. {c}{s}.", .{ name, role_text, r.name, ignored, std.ascii.toUpper(own[0]), own[1..] });
                }
            }
            // An id reference: each word, from a static value.
            if (!has(w.ar.refs, low) or w.ids.open) continue;
            const t = switch (at.value) {
                .text => |t| t,
                else => continue,
            };
            const value = t.text(w.src);
            var it = std.mem.tokenizeAny(u8, value, " \t\r\n\x0c");
            while (it.next()) |word| {
                const id = try gen.decode(w.a, word);
                if (has(w.ids.ids, id)) continue;
                const pos: u32 = t.start + @as(u32, @intCast(it.index - word.len));
                try w.warn(pos, pos + @as(u32, @intCast(word.len)), "ARIA ID", "`{s}=\"{s}\"`: no element has `id=\"{s}\"` in this template, its blocks, snippets and components, so the reference names nothing.{s}", .{ name, value, id, try scopem.idHint(w.a, w.ids.ids, id) });
            }
        }
    }

    fn roleNames(w: *Walk) ![]const []const u8 {
        var o: std.ArrayList([]const u8) = .empty;
        for (w.ar.roles) |r| try o.append(w.a, r.name);
        return o.items;
    }

    fn attrNames(w: *Walk) ![]const []const u8 {
        var o: std.ArrayList([]const u8) = .empty;
        try o.appendSlice(w.a, w.ar.globals);
        try o.appendSlice(w.a, w.ar.unchecked);
        for (w.ar.roles) |r| for (r.attrs) |x| if (!has(o.items, x)) try o.append(w.a, x);
        return o.items;
    }
};

fn has(list: []const []const u8, name: []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, x, name)) return true;
    return false;
}

fn lower(a: Allocator, s: []const u8) ![]const u8 {
    const o = try a.alloc(u8, s.len);
    return std.ascii.lowerString(o, s);
}

/// The ARIA warnings of a template (`file`, parsed from `src`), in source order. None when
/// the schema has no `aria` tables.
pub fn check(a: Allocator, sc: *const schemam.Schema, src: []const u8, file: parse.File, comps: scopem.Components) Allocator.Error![]const Warning {
    const ar = if (sc.aria) |*x| x else return &.{};
    var w: Walk = .{ .a = a, .ar = ar, .src = src, .ids = try scopem.templateIds(a, sc, src, file, comps) };
    try w.nodes(file.nodes);
    std.sort.insertion(Warning, w.out.items, {}, struct {
        fn lt(_: void, x: Warning, y: Warning) bool {
            return x.start < y.start;
        }
    }.lt);
    return w.out.items;
}
