//! P5 resolve, P6 analyse, P7 lower, P8 emit (docs/TEMPLATES_DESIGN.md 5.4 to 5.9).

const std = @import("std");
const lex = @import("lex.zig");
const parse = @import("parse.zig");
const typewalk = @import("typewalk.zig");
const diagm = @import("diag.zig");
const srcmap = @import("srcmap.zig");
const scopem = @import("scope.zig");
const urls = @import("urls");
const schemam = @import("schema.zig");
const Schema = schemam.Schema;
const Diag = diagm.Diag;
const Allocator = std.mem.Allocator;

/// The version in the header of generated files and in the plugins' ConfigureRequest: the
/// `.version` of build.zig.zon, as `boink --version` (zig/boink/build.zig addModules).
pub const version = @import("build_info").version;

const E = error{ Reported, OutOfMemory };

// ---- attribute kinds and modifiers (docs/BOINK_SCHEMA.md 2.1, steps D1 and D2) ----

/// What gen makes of an attribute. The parser gives only the form, prefix, arg and
/// modifiers; the frontend schema (schema.zig) gives each prefix its meaning.
pub const AttrKind = enum { plain, bind, hole, on, static };
pub const Mode = enum { none, shape, full };

pub fn kindOf(sc: *const Schema, at: parse.Attr) AttrKind {
    return switch (at.form) {
        .plain => .plain,
        .on => .on,
        // A pass prefix (`xlink:href`) is a plain attribute; `checkMods` rejects any other
        // prefix that the schema does not know.
        .directive => if (sc.directive(at.prefix)) |d| switch (d.form) {
            .hole => .hole,
            .bind => .bind,
            .static => .static,
        } else .plain,
    };
}

fn has(list: []const []const u8, name: []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, x, name)) return true;
    return false;
}

/// `STYLE` of `style`: the title of a directive's messages.
fn upper(a: Allocator, s: []const u8) ![]const u8 {
    const o = try a.alloc(u8, s.len);
    return std.ascii.upperString(o, s);
}

/// The mode of a handler: its mode word (`|shape` or `|full`) in any place; `checkMods`
/// has accepted the modifiers.
fn modeOf(at: parse.Attr, src: []const u8) Mode {
    for (at.mods) |m| {
        if (std.mem.eql(u8, m.text(src), "shape")) return .shape;
        if (std.mem.eql(u8, m.text(src), "full")) return .full;
    }
    return .none;
}

/// True when the handler has the modifier `|word` (`prevent`, `stop`; JF4).
fn hasMod(at: parse.Attr, src: []const u8, word: []const u8) bool {
    for (at.mods) |m| if (std.mem.eql(u8, m.text(src), word)) return true;
    return false;
}

/// The words a handler takes after a bar (JF4): one mode word and the handler modifiers
/// (EV1: `|capture` and `|lock` of a pointer handler).
const handler_words = [_][]const u8{ "shape", "full", "prevent", "stop", "capture", "lock" };

/// The modifier checks of every attribute, in source order: on a handler only, at most one
/// mode word (`|shape` or `|full`), and `|prevent` and `|stop` each once, if the target
/// honors them (JF4). Runs first, as the parser did before D1. Then the prefix of
/// a directive: the schema must know it (a directive or a pass prefix). Then its place
/// (D5): a `static` directive with `place = each_item_root` only on the root element of a
/// keyed `{#each}` item. `items`: the nodes are the body of a keyed each.
/// `ctx`: `items`, the nodes are the body of a keyed each; `row`, the body of an each in a table
/// element (its root element is a table row); `table`, the nodes are the children of a table element.
/// `parent`: the tag of the nearest element around the nodes (blocks between them), "" at a
/// template's or a snippet's top.
const ModCtx = struct { items: bool = false, row: bool = false, table: bool = false, parent: []const u8 = "" };

fn checkMods(sc: *const Schema, a: Allocator, src: []const u8, nodes: []const parse.Node, ctx: ModCtx, diag: *Diag) E!void {
    const root = if (ctx.items or ctx.row) itemRoot(src, nodes) else null;
    for (nodes, 0..) |n, k| switch (n) {
        .element => |el| {
            try checkEvents(sc, a, src, &el, diag);
            try checkVocab(sc, a, src, &el, diag);
            for (el.attrs) |at| {
                try checkMod(sc, a, src, el.tag.text(src), at, diag);
                try checkWord(sc, a, src, &el, at, diag);
                if (at.form == .directive and sc.directive(at.prefix) == null and !sc.isPass(at.prefix)) {
                    var names: std.ArrayList([]const u8) = .empty;
                    for (sc.directives) |d| try names.append(a, d.prefix);
                    return diag.report(at.name.start, "UNKNOWN DIRECTIVE", "`{s}`: there is no directive `{s}:`. The directives are {s}.{s}", .{ at.name.text(src), at.prefix, try schemam.listText(a, names.items, "", ":"), try noEngineHint(sc, a, at.prefix) });
                }
                if (kindOf(sc, at) == .hole) try checkHoleName(sc.directive(at.prefix).?, src, at, diag);
                if (kindOf(sc, at) == .static and sc.directive(at.prefix).?.place == .each_item_root and (root != k or !ctx.items))
                    return diag.report(at.name.start, "PLACE", "`{s}` goes only on the root element of a keyed `{{#each}}` item: the one element of the item's body, in an each with a key (`{{#each xs as x (x.id)}}`).", .{at.name.text(src)});
                if (kindOf(sc, at) == .static) try checkRowKind(sc, src, sc.directive(at.prefix).?, at, ctx.row and root == k, diag);
                if (kindOf(sc, at) == .static) try checkSwapKind(sc, a, src, sc.directive(at.prefix).?, at, &el, diag);
                if (kindOf(sc, at) == .static) try checkDiscloseKind(sc, src, sc.directive(at.prefix).?, at, ctx.parent, diag);
            }
            if (sc.isTable(el.tag.text(src))) for (el.kids) |kid| switch (kid) {
                .each => |x| {
                    try checkTableItem(src, el.tag.text(src), x.open, x.body, diag);
                    if (x.else_) |e| try checkTableItem(src, el.tag.text(src), x.open, e, diag);
                },
                else => {},
            };
            try checkMods(sc, a, src, el.kids, .{ .table = sc.isTable(el.tag.text(src)), .parent = el.tag.text(src) }, diag);
        },
        .if_ => |x| {
            for (x.arms) |arm| try checkMods(sc, a, src, arm.body, .{ .parent = ctx.parent }, diag);
            if (x.else_) |e| try checkMods(sc, a, src, e, .{ .parent = ctx.parent }, diag);
        },
        .each => |x| {
            try checkMods(sc, a, src, x.body, .{ .items = x.key != null, .row = ctx.table, .parent = ctx.parent }, diag);
            if (x.else_) |e| try checkMods(sc, a, src, e, .{ .parent = ctx.parent }, diag);
        },
        .key => |x| try checkMods(sc, a, src, x.body, .{ .parent = ctx.parent }, diag),
        .match_ => |x| for (x.cases) |cs| try checkMods(sc, a, src, cs.body, .{ .parent = ctx.parent }, diag),
        .snippet => |x| try checkMods(sc, a, src, x.body, .{}, diag),
        .await_ => |x| {
            try checkMods(sc, a, src, x.pending, .{ .parent = ctx.parent }, diag);
            if (x.then_) |pt| try checkMods(sc, a, src, pt.body, .{ .parent = ctx.parent }, diag);
            if (x.catch_) |pt| try checkMods(sc, a, src, pt.body, .{ .parent = ctx.parent }, diag);
        },
        .text, .expr, .const_, .render => {},
    };
}

/// NV1b: on a schema with `refused_attrs` (Blitz), each plain attribute of the listed element
/// with a literal value that the host cannot show is the error REFUSED ATTRIBUTE, at its name:
/// a flag or text for an entry with no `over`; a whole number over `over` for the others (a
/// `size` of `2`). A hole or mixed value is the runtime's. All are reported, then the compile
/// stops.
fn checkRefusedAttrs(sc: *const Schema, src: []const u8, nodes: []const parse.Node, diag: *Diag) E!void {
    if (sc.refused_attrs.len == 0) return;
    const before = diag.errors;
    try refusedAttrsIn(sc, src, nodes, diag);
    if (diag.errors > before) return error.Reported;
}

fn refusedAttrsIn(sc: *const Schema, src: []const u8, nodes: []const parse.Node, diag: *Diag) E!void {
    for (nodes) |n| switch (n) {
        .element => |el| {
            const tag = el.tag.text(src);
            for (sc.refused_attrs) |r| if (std.mem.eql(u8, r.tag, tag)) for (el.attrs) |at| {
                if (kindOf(sc, at) != .plain or !std.mem.eql(u8, at.name.text(src), r.attr)) continue;
                if (r.over) |over| {
                    const text = switch (at.value) {
                        .text => |t| t.text(src),
                        else => continue,
                    };
                    const num = std.fmt.parseInt(u32, std.mem.trim(u8, text, " \t\r\n"), 10) catch continue;
                    if (num <= over) continue;
                } else switch (at.value) {
                    .none, .text => {},
                    .expr, .mixed => continue,
                }
                switch (diag.report(at.name.start, "REFUSED ATTRIBUTE", "`<{s} {s}>`: {s}", .{ tag, r.attr, r.doc })) {
                    error.Reported => {},
                    else => |e| return e,
                }
            };
            try refusedAttrsIn(sc, src, el.kids, diag);
        },
        .if_ => |x| {
            for (x.arms) |arm| try refusedAttrsIn(sc, src, arm.body, diag);
            if (x.else_) |e| try refusedAttrsIn(sc, src, e, diag);
        },
        .each => |x| {
            try refusedAttrsIn(sc, src, x.body, diag);
            if (x.else_) |e| try refusedAttrsIn(sc, src, e, diag);
        },
        .key => |x| try refusedAttrsIn(sc, src, x.body, diag),
        .match_ => |x| for (x.cases) |cs| try refusedAttrsIn(sc, src, cs.body, diag),
        .snippet => |x| try refusedAttrsIn(sc, src, x.body, diag),
        .await_ => |x| {
            try refusedAttrsIn(sc, src, x.pending, diag);
            if (x.then_) |pt| try refusedAttrsIn(sc, src, pt.body, diag);
            if (x.catch_) |pt| try refusedAttrsIn(sc, src, pt.body, diag);
        },
        .text, .expr, .const_, .render => {},
    };
}

/// EV1 (G1): on a value element the handler of an event that is its value change is the
/// error VALUE EVENT (schema `value_events`: `onclick` on a checkbox), at the handler's name.
/// The `type` of an `<input>` is its static text in lower case; no `type` is a text input.
/// A `type` that is a hole is a warning for each handler that a value entry of the tag
/// names: boink cannot tell. A `labels` entry holds only for a `<label>` with a `for` or a
/// labelable element (or a component) in it: the browser sends its click on to that control.
/// Not on a component or a `<boink:*>` node. All are reported, then the compile stops.
fn checkValueEvents(sc: *const Schema, a: Allocator, src: []const u8, nodes: []const parse.Node, diag: *Diag) E!void {
    if (sc.value_events.len == 0) return;
    const before = diag.errors;
    try valueEventsIn(sc, a, src, nodes, diag);
    if (diag.errors > before) return error.Reported;
}

fn valueEventsIn(sc: *const Schema, a: Allocator, src: []const u8, nodes: []const parse.Node, diag: *Diag) E!void {
    for (nodes) |n| switch (n) {
        .element => |el| {
            try valueEventsOf(sc, a, src, &el, diag);
            try valueEventsIn(sc, a, src, el.kids, diag);
        },
        .if_ => |x| {
            for (x.arms) |arm| try valueEventsIn(sc, a, src, arm.body, diag);
            if (x.else_) |e| try valueEventsIn(sc, a, src, e, diag);
        },
        .each => |x| {
            try valueEventsIn(sc, a, src, x.body, diag);
            if (x.else_) |e| try valueEventsIn(sc, a, src, e, diag);
        },
        .key => |x| try valueEventsIn(sc, a, src, x.body, diag),
        .match_ => |x| for (x.cases) |cs| try valueEventsIn(sc, a, src, cs.body, diag),
        .snippet => |x| try valueEventsIn(sc, a, src, x.body, diag),
        .await_ => |x| {
            try valueEventsIn(sc, a, src, x.pending, diag);
            if (x.then_) |pt| try valueEventsIn(sc, a, src, pt.body, diag);
            if (x.catch_) |pt| try valueEventsIn(sc, a, src, pt.body, diag);
        },
        .text, .expr, .const_, .render => {},
    };
}

/// The static `type` of an element in lower case ("" when it has none: a text input), or
/// null when it is a hole.
fn staticType(a: Allocator, src: []const u8, el: *const parse.Element) E!?[]const u8 {
    for (el.attrs) |at| if (at.form == .plain and std.ascii.eqlIgnoreCase(at.name.text(src), "type")) return switch (at.value) {
        .none => "",
        .text => |t| try std.ascii.allocLowerString(a, std.mem.trim(u8, try decode(a, t.text(src)), " \t\r\n")),
        .expr, .mixed => null,
    };
    return "";
}

fn valueEventsOf(sc: *const Schema, a: Allocator, src: []const u8, el: *const parse.Element, diag: *Diag) E!void {
    const tag = el.tag.text(src);
    if (scopem.isComponentTag(tag) or std.mem.startsWith(u8, tag, "boink:")) return;
    var typed = false;
    for (sc.value_events) |v| if (std.mem.eql(u8, v.tag, tag) and v.types.len > 0) {
        typed = true;
    };
    const ty: ?[]const u8 = if (typed) try staticType(a, src, el) else "";
    for (el.attrs) |at| {
        if (kindOf(sc, at) != .on or at.arg.start == at.arg.end) continue;
        const ev = at.arg.text(src);
        for (sc.value_events) |v| {
            if (!std.mem.eql(u8, v.tag, tag) or !has(v.events, ev)) continue;
            if (v.types.len > 0) {
                const t = ty orelse {
                    try diag.warn(at.name.start, "VALUE EVENT", "`{s}` on an `<{s}>` whose `type` is a hole: on {s} the click is the value change, and boink cannot tell the type. Write the `type` as text, or read the value with `bind:` or `onchange`.", .{ at.name.text(src), tag, try typeList(a, sc, tag, ev) });
                    break;
                };
                if (!has(v.types, t)) continue;
            }
            if (v.labels and !labelsControl(src, el)) continue;
            switch (diag.report(at.name.start, "VALUE EVENT", "{s}", .{v.doc})) {
                error.Reported => {},
                else => |e| return e,
            }
            break;
        }
    }
}

/// The `type` values of the value entries of `tag` and `ev` for a message: "a checkbox,
/// radio or range".
fn typeList(a: Allocator, sc: *const Schema, tag: []const u8, ev: []const u8) E![]const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    for (sc.value_events) |v| if (std.mem.eql(u8, v.tag, tag) and has(v.events, ev)) for (v.types) |t| try names.append(a, t);
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, "a ");
    for (names.items, 0..) |t, k| try o.print(a, "{s}{s}", .{ if (k == 0) "" else if (k + 1 == names.items.len) " or " else ", ", t });
    return o.items;
}

/// A `<label>` that labels a control (HTML 4.10.4): it has a `for` attribute, or a labelable
/// element in it (not a hidden input), or a component, which may put one there.
fn labelsControl(src: []const u8, el: *const parse.Element) bool {
    for (el.attrs) |at| if (at.form == .plain and std.ascii.eqlIgnoreCase(at.name.text(src), "for")) return true;
    return labelableIn(src, el.kids);
}

fn labelableIn(src: []const u8, nodes: []const parse.Node) bool {
    for (nodes) |n| switch (n) {
        .element => |el| {
            const tag = el.tag.text(src);
            if (scopem.isComponentTag(tag)) return true;
            for ([_][]const u8{ "button", "meter", "output", "progress", "select", "textarea" }) |t| if (std.ascii.eqlIgnoreCase(tag, t)) return true;
            if (std.ascii.eqlIgnoreCase(tag, "input")) {
                const hidden = for (el.attrs) |at| {
                    if (at.form == .plain and std.ascii.eqlIgnoreCase(at.name.text(src), "type") and at.value == .text and std.ascii.eqlIgnoreCase(std.mem.trim(u8, at.value.text.text(src), " \t\r\n"), "hidden")) break true;
                } else false;
                if (!hidden) return true;
            }
            if (labelableIn(src, el.kids)) return true;
        },
        .if_ => |x| {
            for (x.arms) |arm| if (labelableIn(src, arm.body)) return true;
            if (x.else_) |e| if (labelableIn(src, e)) return true;
        },
        .each => |x| {
            if (labelableIn(src, x.body)) return true;
            if (x.else_) |e| if (labelableIn(src, e)) return true;
        },
        .key => |x| if (labelableIn(src, x.body)) return true,
        .match_ => |x| for (x.cases) |cs| if (labelableIn(src, cs.body)) return true,
        .await_ => |x| {
            if (labelableIn(src, x.pending)) return true;
            if (x.then_) |pt| if (labelableIn(src, pt.body)) return true;
            if (x.catch_) |pt| if (labelableIn(src, pt.body)) return true;
        },
        // `{@render}` puts a snippet's elements here: it may hold a control.
        .render => return true,
        .snippet, .text, .expr, .const_ => {},
    };
    return false;
}

/// The table row kinds (MAA2): a kind with `place = table_row` (`in:row_fade`) only on the row
/// of a table element; a layer kind with a `row` (`in:fade`) not on it, with the row kind named.
/// A kind with `no_row` (`animate:flip`) is the error ROW KIND there too, with its text.
/// `on_row`: the element is the root element of an `{#each}` item in a table element.
fn checkRowKind(sc: *const Schema, src: []const u8, d: *const schemam.Directive, at: parse.Attr, on_row: bool, diag: *Diag) E!void {
    const x = sc.argOf(d, at.arg.text(src)) orelse return;
    if (x.place == .table_row and !on_row)
        return diag.report(at.name.start, "PLACE", "`{s}` goes only on the row of a table element (`<list>`): the root element of an `{{#each}}` item in it. The table animates its rows (NSTableView); on another element use a layer kind such as `fade`.", .{at.name.text(src)});
    if (x.row.len > 0 and on_row)
        return diag.report(at.name.start, "ROW KIND", "`{s}` on the row of a table element: the table animates its rows (NSTableView), not their layers. Use `{s}:{s}`.", .{ at.name.text(src), at.prefix, x.row });
    if (x.no_row.len > 0 and on_row)
        return diag.report(at.name.start, "ROW KIND", "`{s}` on the row of a table element: {s}", .{ at.name.text(src), x.no_row });
}

/// The swap kind (MAA3): a kind with `place = swap_container` (`transition:swap`) only on an
/// element with `swap` (a stack) that has a branch child whose children a batch swaps: an
/// `{#if}` with an `{:else}` (or an `{:else if}`), a `{#match}` or a `{#key}`. An `{#if}` with
/// one arm only has no other branch to swap to. A refused prefix (`in:swap`) is left to the refusal, which says why.
fn checkSwapKind(sc: *const Schema, a: Allocator, src: []const u8, d: *const schemam.Directive, at: parse.Attr, el: *const parse.Element, diag: *Diag) E!void {
    const x = sc.argOf(d, at.arg.text(src)) orelse return;
    if (x.place != .swap_container or sc.refusedOf(at.prefix, at.arg.text(src)) != null) return;
    const tag = el.tag.text(src);
    if (!sc.isSwap(tag))
        return diag.report(at.name.start, "PLACE", "`{s}` goes only on a stack element, {s}, around the `{{#if}}` whose branches it swaps: the stack's layer plays the transition (CATransition). `<{s}>` is not one; put the `{{#if}}` in a `<vstack>` and the swap on it.", .{ at.name.text(src), try sc.swapNames(a), tag });
    const branches = for (el.kids) |kid| switch (kid) {
        .if_ => |blk| if (blk.arms.len > 1 or blk.else_ != null) break true,
        .match_, .key => break true,
        else => {},
    } else false;
    if (!branches)
        return diag.report(at.name.start, "PLACE", "`{s}` on `<{s}>`, which has no child that swaps branches: an `{{#if}}` with an `{{:else}}`, a `{{#match}}` or a `{{#key}}`. A swap plays when a batch takes the children of one branch out and puts another's in; an `{{#if}}` with no `{{:else}}` has no other branch. Add an `{{:else}}`, or use `in:` and `out:` on the element that comes and goes.", .{ at.name.text(src), tag });
}

/// The disclosure kind (MAA4a): a kind with `place = stack_child` (`in:disclose`) only on an
/// element whose parent element (`parent`, blocks between them) is one with `disclose`, whose
/// NSStackView animates the child's hide and show. A refused prefix is left to the refusal.
fn checkDiscloseKind(sc: *const Schema, src: []const u8, d: *const schemam.Directive, at: parse.Attr, parent: []const u8, diag: *Diag) E!void {
    const x = sc.argOf(d, at.arg.text(src)) orelse return;
    if (x.place != .stack_child or sc.refusedOf(at.prefix, at.arg.text(src)) != null) return;
    if (parent.len == 0)
        return diag.report(at.name.start, "PLACE", "`{s}` goes only on a direct child of a `<vstack>` or `<hstack>`, whose NSStackView animates the child's place; this element has no parent element in this template. Put it in the stack here, around its `{{#if}}`.", .{at.name.text(src)});
    if (!sc.isDisclose(parent))
        return diag.report(at.name.start, "PLACE", "`{s}` goes only on a direct child of a `<vstack>` or `<hstack>`, whose NSStackView animates the child's place. Its parent is `<{s}>`; put the element (or its `{{#if}}`) directly in a `<vstack>`, or use a layer kind such as `fade`.", .{ at.name.text(src), parent });
}

/// JU1: on a schema with `script_urls = .refuse` (html), each plain attribute of an element
/// whose literal value the web hosts drop (hostlib/urls.zig `refuses`, after boink's entity
/// decoding) is the error SCRIPT URL, at its name. A mixed value counts when its static
/// start already does (`href="javascript:{x}"`); a hole value is the runtime's. All are
/// reported, then the compile stops. SVG animation values (`to`, `values`) are not checked.
fn checkScriptUrls(sc: *const Schema, a: Allocator, src: []const u8, nodes: []const parse.Node, diag: *Diag) E!void {
    if (sc.script_urls != .refuse) return;
    const before = diag.errors;
    try scriptUrlsIn(sc, a, src, nodes, diag);
    if (diag.errors > before) return error.Reported;
}

fn scriptUrlsIn(sc: *const Schema, a: Allocator, src: []const u8, nodes: []const parse.Node, diag: *Diag) E!void {
    for (nodes) |n| switch (n) {
        .element => |el| {
            const tag = el.tag.text(src);
            if (!scopem.isComponentTag(tag) and !std.mem.startsWith(u8, tag, "boink:")) for (el.attrs) |at| {
                if (kindOf(sc, at) != .plain) continue;
                const name = at.name.text(src);
                // The value as written, and its static start.
                const shown: []const u8, const start: []const u8 = switch (at.value) {
                    .none, .expr => continue,
                    .text => |t| .{ t.text(src), t.text(src) },
                    .mixed => |parts| .{ src[partStart(parts[0])..partEnd(parts[parts.len - 1])], switch (parts[0]) {
                        .text => |t| t.text(src),
                        .expr => continue,
                    } },
                };
                if (!urls.refuses(name, try decode(a, start))) continue;
                switch (diag.report(at.name.start, "SCRIPT URL", "`{s}=\"{s}\"`: the web runtime drops a `javascript:` URL in `{s}`, so this attribute does nothing. Use a handler, `onclick={{|_| ...}}`.", .{ name, shown, name })) {
                    error.Reported => {},
                    else => |e| return e,
                }
            };
            try scriptUrlsIn(sc, a, src, el.kids, diag);
        },
        .if_ => |x| {
            for (x.arms) |arm| try scriptUrlsIn(sc, a, src, arm.body, diag);
            if (x.else_) |e| try scriptUrlsIn(sc, a, src, e, diag);
        },
        .each => |x| {
            try scriptUrlsIn(sc, a, src, x.body, diag);
            if (x.else_) |e| try scriptUrlsIn(sc, a, src, e, diag);
        },
        .key => |x| try scriptUrlsIn(sc, a, src, x.body, diag),
        .match_ => |x| for (x.cases) |cs| try scriptUrlsIn(sc, a, src, cs.body, diag),
        .snippet => |x| try scriptUrlsIn(sc, a, src, x.body, diag),
        .await_ => |x| {
            try scriptUrlsIn(sc, a, src, x.pending, diag);
            if (x.then_) |pt| try scriptUrlsIn(sc, a, src, pt.body, diag);
            if (x.catch_) |pt| try scriptUrlsIn(sc, a, src, pt.body, diag);
        },
        .text, .expr, .const_, .render => {},
    };
}

/// DS2: a `{@const}` names a value inside a block: an `{#if}` arm or its `{:else}`, an `{#each}`
/// body or its `{:else}`, an `{#await}` part, a `{#key}` body, a `{#snippet}` body, a `{:case}`
/// body, or the content of a component use (its children and its `{#snippet}`s, and the
/// fallback of a slot). An element is no block. Elsewhere it is the error CONST PLACE; all are
/// reported, then the compile stops.
fn checkConstPlace(src: []const u8, nodes: []const parse.Node, diag: *Diag) E!void {
    const before = diag.errors;
    try constPlaceIn(src, nodes, false, diag);
    if (diag.errors > before) return error.Reported;
}

fn constPlaceIn(src: []const u8, nodes: []const parse.Node, in_block: bool, diag: *Diag) E!void {
    for (nodes) |n| switch (n) {
        .const_ => |c| if (!in_block) switch (diag.report(c.open, "CONST PLACE", "`{{@const}}` names a value inside a block (`{{#if}}`, `{{#each}}`, `{{#await}}` part, `{{#key}}`, `{{#snippet}}`, `{{:case}}` body, the content of a component use). For a value of the whole template, write a script function, `total : Model -> U64`, `total = |m| m.rows.len()`, and read it as `{{total(model)}}`.", .{})) {
            error.Reported => {},
            else => |e| return e,
        },
        .element => |el| try constPlaceIn(src, el.kids, in_block or scopem.isComponentTag(el.tag.text(src)), diag),
        .if_ => |x| {
            for (x.arms) |arm| try constPlaceIn(src, arm.body, true, diag);
            if (x.else_) |e| try constPlaceIn(src, e, true, diag);
        },
        .each => |x| {
            try constPlaceIn(src, x.body, true, diag);
            if (x.else_) |e| try constPlaceIn(src, e, true, diag);
        },
        .key => |x| try constPlaceIn(src, x.body, true, diag),
        .match_ => |x| for (x.cases) |cs| try constPlaceIn(src, cs.body, true, diag),
        .snippet => |x| try constPlaceIn(src, x.body, true, diag),
        .await_ => |x| {
            try constPlaceIn(src, x.pending, true, diag);
            if (x.then_) |pt| try constPlaceIn(src, pt.body, true, diag);
            if (x.catch_) |pt| try constPlaceIn(src, pt.body, true, diag);
        },
        .render => |r| if (r.fallback) |f| try constPlaceIn(src, f, true, diag),
        .text, .expr => {},
    };
}

/// The source range of a part of a mixed attribute value: an expression with its braces.
fn partStart(p: parse.Part) u32 {
    return switch (p) {
        .text => |t| t.start,
        .expr => |e| e.span.start - 1,
    };
}
fn partEnd(p: parse.Part) u32 {
    return switch (p) {
        .text => |t| t.end,
        .expr => |e| e.span.end + 1,
    };
}

/// HE1: every hole in the content of a `hole_free` element of the schema (`<template>`,
/// `<noscript>`, `<iframe>`, ...) is the error INERT HOLE, at the hole. All of them are
/// reported, then the compile stops. The element's own attributes can be holes.
fn checkHoleFree(sc: *const Schema, a: Allocator, src: []const u8, nodes: []const parse.Node, diag: *Diag) E!void {
    if (sc.hole_free.len == 0) return;
    const before = diag.errors;
    try holeFreeIn(sc, a, src, nodes, null, diag);
    if (diag.errors > before) return error.Reported;
}

/// `nodes` checked for HE1; `in` is the `hole_free` element around them, if any.
fn holeFreeIn(sc: *const Schema, a: Allocator, src: []const u8, nodes: []const parse.Node, in: ?*const parse.Element, diag: *Diag) E!void {
    for (nodes) |*n| {
        const hole: ?struct { pos: u32, what: []const u8 } = switch (n.*) {
            .element => |*el| blk: {
                const tag = el.tag.text(src);
                if (in != null and (scopem.isComponentTag(tag) or std.mem.startsWith(u8, tag, "boink:")))
                    break :blk .{ .pos = el.open, .what = try std.fmt.allocPrint(a, "`<{s}>`", .{tag}) };
                if (in != null) for (el.attrs) |at| {
                    const dynamic = kindOf(sc, at) != .plain or switch (at.value) {
                        .expr, .mixed => true,
                        .none, .text => false,
                    };
                    if (dynamic) try inertHole(sc, a, src, in.?, at.name.start, try std.fmt.allocPrint(a, "`{s}`", .{at.name.text(src)}), diag);
                };
                try holeFreeIn(sc, a, src, el.kids, in orelse if (sc.holeFree(tag) != null) el else null, diag);
                break :blk null;
            },
            .expr => |e| .{ .pos = e.span.start - 1, .what = try std.fmt.allocPrint(a, "`{{{s}}}`", .{src[e.span.start..e.span.end]}) },
            .if_ => |x| .{ .pos = x.open, .what = "`{#if}`" },
            .each => |x| .{ .pos = x.open, .what = "`{#each}`" },
            .key => |x| .{ .pos = x.open, .what = "`{#key}`" },
            .await_ => |x| .{ .pos = x.open, .what = "`{#await}`" },
            .match_ => |x| .{ .pos = x.open, .what = "`{#match}`" },
            .render => |x| .{ .pos = x.open, .what = "`{@render}`" },
            // A snippet is drawn where it is rendered; `{@const}` draws nothing.
            .text, .snippet, .const_ => null,
        };
        if (in == null) {
            // Blocks outside a `hole_free` element: their bodies may hold one.
            switch (n.*) {
                .if_ => |x| {
                    for (x.arms) |arm| try holeFreeIn(sc, a, src, arm.body, null, diag);
                    if (x.else_) |e| try holeFreeIn(sc, a, src, e, null, diag);
                },
                .each => |x| {
                    try holeFreeIn(sc, a, src, x.body, null, diag);
                    if (x.else_) |e| try holeFreeIn(sc, a, src, e, null, diag);
                },
                .key => |x| try holeFreeIn(sc, a, src, x.body, null, diag),
                .match_ => |x| for (x.cases) |cs| try holeFreeIn(sc, a, src, cs.body, null, diag),
                .snippet => |x| try holeFreeIn(sc, a, src, x.body, null, diag),
                .await_ => |x| {
                    try holeFreeIn(sc, a, src, x.pending, null, diag);
                    if (x.then_) |pt| try holeFreeIn(sc, a, src, pt.body, null, diag);
                    if (x.catch_) |pt| try holeFreeIn(sc, a, src, pt.body, null, diag);
                },
                else => {},
            }
        } else if (hole) |h| try inertHole(sc, a, src, in.?, h.pos, h.what, diag);
    }
}

fn inertHole(sc: *const Schema, a: Allocator, src: []const u8, in: *const parse.Element, pos: u32, what: []const u8, diag: *Diag) E!void {
    const tag = in.tag.text(src);
    const h = sc.holeFree(tag).?;
    const where = try std.fmt.allocPrint(a, "{s} in `<{s}>` ({f})", .{ what, tag, diag.loc(in.open) });
    const r = switch (h.why) {
        .detached => diag.report(pos, "INERT HOLE", "{s}: the content of `<{s}>` is not in the document, so the runtime cannot reach a hole there (it throws when the page mounts). Move it out of the `<{s}>`, or write the content as static markup.{s}{s}", .{ where, tag, tag, if (h.hint.len > 0) " " else "", h.hint }),
        .text => diag.report(pos, "INERT HOLE", "{s}: the browser's HTML parser reads the content of `<{s}>` as text, so the hole shows in the server render but does not hydrate. Move it out of the `<{s}>`, or write the content as static markup.{s}{s}", .{ where, tag, tag, if (h.hint.len > 0) " " else "", h.hint }),
    };
    switch (r) {
        error.Reported => {},
        else => |e| return e,
    }
}

/// T11 (docs/BOINK_SCHEMA.md 21.3): the body of an `{#each}` (or its `{:else}`) in a table
/// element (`list` of macOS, an NSTableView) is one table row, so it is one element, with
/// only white space text and `{@const}` lines beside it. A second element, another node or
/// no element is a boink error at its place. A component counts as one element.
fn checkTableItem(src: []const u8, tag: []const u8, open: u32, nodes: []const parse.Node, diag: *Diag) E!void {
    var root = false;
    for (nodes) |n| {
        const at: u32 = switch (n) {
            .element => |el| {
                if (!root) {
                    root = true;
                    continue;
                }
                return diag.report(el.open, "TABLE ROW", "`<{s}>`: a second top-level element in an item of an `{{#each}}` in `<{s}>`. Each item in a table element is one table row, so its body is one element: put the elements of the item in one element.", .{ el.tag.text(src), tag });
            },
            .text => |t| if (std.mem.trim(u8, t.text(src), " \t\r\n").len == 0) continue else t.start,
            .const_ => continue,
            .expr => |e| e.span.start - 1,
            .if_ => |x| x.open,
            .each => |x| x.open,
            .key => |x| x.open,
            .snippet => |x| x.open,
            .render => |x| x.open,
            .await_ => |x| x.open,
            .match_ => |x| x.open,
        };
        return diag.report(at, "TABLE ROW", "An item of an `{{#each}}` in `<{s}>` is one table row, so its body is one element, with only white space and `{{@const}}` lines beside it. This is not an element.", .{tag});
    }
    if (!root) return diag.report(open, "TABLE ROW", "An item of this `{{#each}}` in `<{s}>` is one table row, so its body is one element; it has none.", .{tag});
}

/// The hint of an unknown directive that is an animation directive of another target, on a
/// target with no engine (docs/ANIMATION_ENGINES.md 6.2): "the dvui target has no animation
/// engine". Empty: no hint.
fn noEngineHint(sc: *const Schema, a: Allocator, prefix: []const u8) ![]const u8 {
    if (sc.engine.len > 0) return "";
    for (schemam.targets) |t| if (t.directive(prefix)) |d| if (t.isEngine(d))
        return std.fmt.allocPrint(a, " The {s} target has no animation engine: `{s}:` is an animation directive of the {s} target ({s}), docs/ANIMATION_ENGINES.md 6.", .{ sc.name, prefix, t.name, t.engine });
    return "";
}

/// A closed vocabulary (DVUI, docs/BOINK_SCHEMA.md 17): the element, each plain attribute
/// (a pass prefix's arg too: `hover:bg`) and each `on<event>` must be in the schema. Not on a
/// component or a `<boink:*>` node, whose names are their own.
fn checkVocab(sc: *const Schema, a: Allocator, src: []const u8, el: *const parse.Element, diag: *Diag) E!void {
    if (!sc.closed) return;
    const tag = el.tag.text(src);
    if (scopem.isComponentTag(tag) or std.mem.startsWith(u8, tag, "boink:")) return;
    const e = sc.element(tag) orelse {
        var names: std.ArrayList([]const u8) = .empty;
        for (sc.elements) |x| try names.append(a, x.name);
        return diag.report(el.tag.start, "UNKNOWN ELEMENT", "`<{s}>`: the {s} target has no element `{s}`.{s}", .{ tag, sc.name, tag, try didYouMean(a, names.items, tag, "<", ">") });
    };
    for (el.attrs) |at| {
        const name = switch (at.form) {
            .on => continue, // `checkEvents`
            .plain => at.name.text(src),
            .directive => if (sc.isPass(at.prefix)) at.arg.text(src) else continue,
        };
        if (sc.isAttr(tag, name)) continue;
        // A2: an attribute that the target took out (the other mobile host's extension) gives its reason, literal or hole.
        for (sc.refused_attrs) |r| if (r.over == null and std.mem.eql(u8, r.tag, tag) and std.mem.eql(u8, r.attr, name))
            return diag.report(at.name.start, "REFUSED ATTRIBUTE", "`<{s} {s}>`: {s}", .{ tag, r.attr, r.doc });
        var names: std.ArrayList([]const u8) = .empty;
        try names.appendSlice(a, sc.attributes);
        try names.appendSlice(a, e.attrs);
        // AX4: where the element takes `aria-<name>` (`label` on a macos `<surface>`), that is
        // the suggestion; the edit distance is too far for `didYouMean`.
        const aria = try std.fmt.allocPrint(a, "aria-{s}", .{name});
        const hint = for (names.items) |n| {
            if (std.mem.eql(u8, n, aria)) break try std.fmt.allocPrint(a, " Did you mean `{s}`?", .{aria});
        } else try didYouMean(a, names.items, name, "", "");
        return diag.report(at.name.start, "UNKNOWN ATTRIBUTE", "`{s}` is not an attribute of `<{s}>` in the {s} target.{s}", .{ at.name.text(src), tag, sc.name, hint });
    }
}

/// XS1 (security): HTML reads attribute names in any case, so a name that is `on` and an
/// ASCII letter, in any case, is an event handler there, and a plain attribute of that name
/// would run its text as script. Such a name is never a plain attribute: in lower case it is
/// a handler (`onclick={|_| ...}`), in another case it is an error that names the lower-case
/// spelling, and its event (lower-cased) must be in the schema's `events` (every target).
/// CE1: on a schema with `custom_events` (html), a lower-case handler for an event that is
/// not in `events` is a custom element event when the tag or the event name has a hyphen
/// (`isCustomEvent`). A text value or no value on such a name that is not a known event is
/// ON ATTRIBUTE: browsers run the text of handler attributes that are not in `events`
/// (Chromium: `onwebkitanimationend`, `onsearch`), so only the name's shape is a safe rule.
/// Not on a component or a `<boink:*>` node, whose attribute names are their own.
fn checkEvents(sc: *const Schema, a: Allocator, src: []const u8, el: *const parse.Element, diag: *Diag) E!void {
    const tag = el.tag.text(src);
    if (scopem.isComponentTag(tag) or std.mem.startsWith(u8, tag, "boink:")) return;
    for (el.attrs) |at| {
        const head = switch (at.form) {
            .directive => continue,
            // `on` alone is the handler of a subscription: its error is the lowering's.
            .on => if (at.arg.start == at.arg.end) continue else src[at.name.start..at.arg.end],
            .plain => at.arg.text(src),
        };
        if (!isEventName(head)) continue;
        const lower = try std.ascii.allocLowerString(a, head);
        const ev = lower[2..];
        const known = sc.isEvent(ev);
        if (!known and at.value != .expr) {
            const why = if (sc.custom_events) " Browsers run the text of handler attributes that are not in the `events` list (Chromium: `onwebkitanimationend`, `onsearch`), and they add new ones." else "";
            const fix = if (sc.custom_events) try std.fmt.allocPrint(a, " For a custom element event, write a handler: `{s}={{|e| ...}}`.", .{lower}) else "";
            return diag.report(at.name.start, "ON ATTRIBUTE", "`{s}` starts with `on` and a letter: a template reads such a name as an event handler, never as a plain attribute.{s} Use another name (`data-{s}`).{s}", .{ head, why, lower, fix });
        }
        // EV1: a retired name says what replaces it.
        if (sc.retired(ev)) |use| return diag.report(at.name.start, "UNKNOWN EVENT", "`{s}`: the {s} target has no event `{s}`: {s}", .{ head, sc.name, ev, use });
        const custom = !known and sc.custom_events and isCustomEvent(tag, ev);
        if (!known and !custom) {
            const tail = if (sc.events.len <= 16)
                try std.fmt.allocPrint(a, " The events are {s}.", .{try schemam.listText(a, sc.events, "on", "")})
            else
                try std.fmt.allocPrint(a, "{s} The events are the `events` list of the {s} schema.", .{ try didYouMean(a, sc.events, ev, "on", ""), sc.name });
            const ce = if (sc.custom_events) " A custom element event goes on an element whose tag has a hyphen (`<sl-input>`), or has a hyphen in its name (`onsl-change`); its name is lower-case letters, digits and `-`." else "";
            return diag.report(at.name.start, "UNKNOWN EVENT", "`{s}`: the {s} target sends no event `{s}`.{s}{s} A name that starts with `on` and a letter, in any case, is an event handler, never a plain attribute.", .{ head, sc.name, ev, tail, ce });
        }
        // The whole name, not only the form: `onkeyDown` is the form `on`, and it would listen
        // to `keyDown`, which no browser sends (CE1, F1).
        if (!std.mem.eql(u8, head, lower)) {
            const limit = if (custom) " A custom event name with upper-case letters cannot be written in a template: listen to it with `Html.on` in a plain view." else "";
            return diag.report(at.name.start, "EVENT CASE", "`{s}`: an event handler is written in lower case: `{s}={{|_| ...}}`. HTML reads attribute names in any case, so `{s}` would be the `{s}` attribute, and its text would run as script.{s}", .{ head, lower, head, lower, limit });
        }
    }
}

/// CE1: a custom element event: lower-case letters, digits and `-` (safe in the generated
/// Roc string and in `addEventListener`), and the tag or the event name has a hyphen. No
/// DOM event has a hyphen, so `onsl-change` is never a typo of one; `<div onmychange>`
/// stays UNKNOWN EVENT.
fn isCustomEvent(tag: []const u8, ev: []const u8) bool {
    for (ev) |c| if (!(std.ascii.isLower(c) or std.ascii.isDigit(c) or c == '-')) return false;
    return std.mem.indexOfScalar(u8, tag, '-') != null or std.mem.indexOfScalar(u8, ev, '-') != null;
}

/// `on` and an ASCII letter, in any case: the name of an event handler in HTML.
fn isEventName(name: []const u8) bool {
    return name.len > 2 and std.ascii.toLower(name[0]) == 'o' and std.ascii.toLower(name[1]) == 'n' and std.ascii.isAlphabetic(name[2]);
}

/// XS1: the arg of a hole directive with a name rule. `style:` takes one CSS property name, so
/// `style:={v}`, `style:{n}={v}` and `style:color;background={v}` are errors: the name is the
/// author's text, and the value scanner sets only that one property.
fn checkHoleName(d: *const schemam.Directive, src: []const u8, at: parse.Attr, diag: *Diag) E!void {
    switch (d.names) {
        .any => {},
        .css_property => {
            const arg = at.arg.text(src);
            if (schemam.isCssProperty(arg)) return;
            if (arg.len == 0) return diag.report(at.name.start, "STYLE", "`{s}:` names no CSS property: write the property after `{s}:`, `{s}:color={{v}}`.", .{ at.prefix, at.prefix, at.prefix });
            return diag.report(at.arg.start, "STYLE", "`{s}:{s}`: `{s}` is not a CSS property name. A `{s}:` name is one property, in letters, digits and `-` (`{s}:background-color={{v}}`), or a custom property (`{s}:--gap={{v}}`).", .{ at.prefix, arg, arg, at.prefix, at.prefix, at.prefix });
        },
    }
}

/// The name of a plain attribute for its schema entries: the arg of a pass prefix (`bg` of
/// `hover:bg`), else the name.
pub fn plainName(sc: *const Schema, at: parse.Attr, src: []const u8) []const u8 {
    return if (at.form == .directive and sc.isPass(at.prefix)) at.arg.text(src) else at.name.text(src);
}

/// A+ (T7): the static value of a typed attribute with `words` must be one of them
/// (`weight="bold"` in DVUI is an error; `weight="700"` passes). Not on a component or a
/// `<boink:*>` node, whose attributes are their own.
fn checkWord(sc: *const Schema, a: Allocator, src: []const u8, el: *const parse.Element, at: parse.Attr, diag: *Diag) E!void {
    if (kindOf(sc, at) != .plain) return;
    const tag = el.tag.text(src);
    if (scopem.isComponentTag(tag) or std.mem.startsWith(u8, tag, "boink:")) return;
    const name = plainName(sc, at, src);
    const t = sc.typedOf(tag, name) orelse return;
    // FM3: a typed attribute with no static form (`aria-invalid` takes a `Bool`).
    if (!t.static) switch (at.value) {
        .expr => return,
        .none, .text, .mixed => {
            const text = switch (at.value) {
                .text => |x| try decode(a, x.text(src)),
                else => "",
            };
            // A2: a non-Bool typed attribute (`palette` of a mobile target) gets its own text.
            if (!std.mem.startsWith(u8, t.doc, "Bool")) return diag.report(at.name.start, "TYPED ATTRIBUTE", "`<{s} {s}>` takes a `{s}` from a hole: write `{s}={{value}}`, a literal is not allowed.", .{ tag, at.name.text(src), t.doc, at.name.text(src) });
            const lit = std.mem.eql(u8, text, "true") or std.mem.eql(u8, text, "false");
            return diag.report(at.name.start, "TYPED ATTRIBUTE", "`{s}` takes a `{s}` in braces, not text: write `{s}={{{s}}}`{s}.", .{ at.name.text(src), t.doc, at.name.text(src), if (lit) (if (std.mem.eql(u8, text, "true")) "Bool.True" else "Bool.False") else "cond", if (lit) "" else " with a `Bool` `cond`, so the value is never a string the browser reads wrong" });
        },
    };
    if (t.words.len == 0) return;
    var word: []const u8 = "";
    var pos: u32 = at.name.start;
    switch (at.value) {
        .none => {},
        .text => |x| {
            word = try decode(a, x.text(src));
            pos = x.start;
        },
        .expr, .mixed => return,
    }
    if (has(t.words, word)) return;
    const hint = try didYouMean(a, t.words, word, "", "");
    const tail = if (hint.len > 0) hint else try std.fmt.allocPrint(a, " The values are {s}.", .{try schemam.listText(a, t.words, "", "")});
    return diag.report(pos, "UNKNOWN VALUE", "`{s}=\"{s}\"`: the {s} target has no `{s}` value `{s}`.{s}{s}", .{ at.name.text(src), word, sc.name, name, word, tail, if (std.mem.eql(u8, t.value, "boink_str({value})")) "" else try std.fmt.allocPrint(a, " Or a typed value in braces: `{s}={{...}}` ({s}).", .{ at.name.text(src), t.doc }) });
}

/// ` Did you mean `x`?`: the name of `names` nearest to `word` (at most 2 edits, and fewer
/// than half its letters), else "".
pub fn didYouMean(a: Allocator, names: []const []const u8, word: []const u8, pre: []const u8, post: []const u8) ![]const u8 {
    var best: ?[]const u8 = null;
    var best_d: usize = @min(3, (word.len + 1) / 2);
    for (names) |n| {
        const d = editDistance(n, word);
        if (d < best_d) {
            best = n;
            best_d = d;
        }
    }
    const n = best orelse return "";
    return std.fmt.allocPrint(a, " Did you mean `{s}{s}{s}`?", .{ pre, n, post });
}

/// The number of one-letter edits from `x` to `y` (names up to 64 letters; longer: their length).
fn editDistance(x: []const u8, y: []const u8) usize {
    if (x.len > 64 or y.len > 64) return @max(x.len, y.len);
    var row: [65]usize = undefined;
    for (0..y.len + 1) |j| row[j] = j;
    for (x, 1..) |cx, i| {
        var diag_v = row[0];
        row[0] = i;
        for (y, 1..) |cy, j| {
            const up = row[j];
            row[j] = @min(@min(row[j] + 1, row[j - 1] + 1), diag_v + @intFromBool(cx != cy));
            diag_v = up;
        }
    }
    return row[y.len];
}

/// The index of the root element of an item body: its one element, with only white space
/// text and `{@const}` lines next to it. Null when the body has another node.
pub fn itemRoot(src: []const u8, nodes: []const parse.Node) ?usize {
    var root: ?usize = null;
    for (nodes, 0..) |n, k| switch (n) {
        .element => {
            if (root != null) return null;
            root = k;
        },
        .text => |t| if (std.mem.trim(u8, t.text(src), " \t\r\n").len != 0) return null,
        .const_ => {},
        else => return null,
    };
    return root;
}

fn checkMod(sc: *const Schema, a: Allocator, src: []const u8, tag: []const u8, at: parse.Attr, diag: *Diag) E!void {
    if (at.mods.len == 0) return;
    // A `static` directive: each modifier is one of its entry's (`|global`).
    if (kindOf(sc, at) == .static) {
        const d = sc.directive(at.prefix).?;
        for (at.mods) |m| if (d.mod(m.text(src)) == null) {
            var names: std.ArrayList([]const u8) = .empty;
            for (d.mods) |x| try names.append(a, x.name);
            return diag.report(m.start - 1, "MODIFIER", "Unknown modifier `|{s}`: the modifiers of `{s}:` are {s}.", .{ m.text(src), at.prefix, try schemam.listText(a, names.items, "|", "") });
        };
        return;
    }
    const name = at.name.text(src);
    // The words: each is known, one mode word, each handler modifier once.
    var mode_seen = false;
    for (at.mods, 0..) |m, k| {
        const w = m.text(src);
        const bar = m.start - 1;
        // `|quiet` warned in boink 0.13.0 and is an error since 0.14.0 (W7).
        if (std.mem.eql(u8, w, "quiet")) return diag.report(bar, "QUIET IS GONE", "`|quiet` is gone (boink 0.14.0): the labels say what the handler writes (an item field is `xs[].f`), and the mode is inferred. Remove `|quiet` (docs/BOINK_WRITES.md 3.7).", .{});
        if (!has(&handler_words, w)) return diag.report(bar, "MODIFIER", "Unknown modifier `|{s}`: the modifiers of a handler are `|shape`, `|full`, `|prevent`, `|stop`, `|capture` and `|lock`.{s}", .{ w, try didYouMean(a, &handler_words, w, "|", "") });
        if (std.mem.eql(u8, w, "shape") or std.mem.eql(u8, w, "full")) {
            if (mode_seen) return diag.report(bar, "MODIFIER", "`{s}`: a handler takes one mode modifier, `|shape` or `|full`.", .{name});
            mode_seen = true;
        } else for (at.mods[0..k]) |p| if (std.mem.eql(u8, p.text(src), w))
            return diag.report(bar, "MODIFIER", "`{s}`: `|{s}` is written twice.", .{ name, w });
    }
    if (kindOf(sc, at) != .on) {
        const first = at.mods[0].text(src);
        if (std.mem.eql(u8, first, "shape") or std.mem.eql(u8, first, "full")) return diag.report(at.name.start, "MODIFIER", "Only a handler (`on...`) takes a mode modifier.", .{});
        return diag.report(at.name.start, "MODIFIER", "Only a handler (`on...`) takes `|{s}`.", .{first});
    }
    // The handler modifiers (JF4): not on a subscription, and only those the target honors.
    for (at.mods) |m| {
        const w = m.text(src);
        if (std.mem.eql(u8, w, "shape") or std.mem.eql(u8, w, "full")) continue;
        const bar = m.start - 1;
        if (at.arg.start == at.arg.end) {
            // `on` alone on an element that is not a subscription: its error is the lowering's.
            if (!std.mem.startsWith(u8, tag, "boink:")) return;
            return diag.report(bar, "MODIFIER", "`{s}`: the handler of a subscription takes no `|prevent`, `|stop`, `|capture` or `|lock`. For a key, `Html.keyboard` has its own `prevent`.", .{name});
        }
        if (!has(sc.handler_mods, w)) return diag.report(bar, "MODIFIER", "`{s}`: the {s} target cannot honor `|{s}`: {s}. Remove `|{s}`.", .{ name, sc.name, w, sc.handlerModDoc(w), w });
        // EV1: `|capture` and `|lock` only on the events of `handler_mods_on` (`onpointerdown`).
        if (sc.handlerModOn(w)) |on| if (!has(on, at.arg.text(src))) {
            const why = sc.handlerModOnDoc(w);
            if (why.len > 0) return diag.report(bar, "MODIFIER", "`{s}`: `|{s}` goes only on {s}: {s}. Remove `|{s}`.", .{ name, w, try schemam.listText(a, on, "on", ""), why, w });
            return diag.report(bar, "MODIFIER", "`{s}`: `|{s}` goes only on {s}: the pointer that goes down there is the one it takes. Write `onpointerdown|{s}={{|e| ...}}`.", .{ name, w, try schemam.listText(a, on, "on", ""), w });
        };
    }
}

// ---- text with a line map ----

const Run = struct { at: u32, src: u32, len: u32 };

/// Generated text with the runs copied from the source (for the line map).
const Buf = struct {
    text: std.ArrayList(u8) = .empty,
    runs: std.ArrayList(Run) = .empty,

    fn s(b: *Buf, a: Allocator, str: []const u8) !void {
        try b.text.appendSlice(a, str);
    }
    fn f(b: *Buf, a: Allocator, comptime fmt: []const u8, args: anytype) !void {
        try b.text.print(a, fmt, args);
    }
    /// Copy `src[start..end]` verbatim; one run per line.
    fn copy(b: *Buf, a: Allocator, src: []const u8, start: u32, end: u32, mapped: bool) !void {
        var p = start;
        while (p < end) {
            const nl: u32 = @intCast(std.mem.indexOfScalarPos(u8, src[0..end], p, '\n') orelse end);
            if (mapped and nl > p) try b.runs.append(a, .{ .at = @intCast(b.text.items.len), .src = p, .len = nl - p });
            try b.text.appendSlice(a, src[p..nl]);
            if (nl < end) try b.text.append(a, '\n');
            p = nl + 1;
        }
    }
    /// Copy `c.buf[start..end]`: mapped when `c` is source text, and with the runs of `c`
    /// that it covers when `c` is spliced text (`Gen.spliceBuf`).
    fn code(b: *Buf, a: Allocator, c: Code, start: u32, end: u32) !void {
        if (c.runs.len == 0) return b.copy(a, c.buf, start, end, c.mapped);
        const base: u32 = @intCast(b.text.items.len);
        for (c.runs) |r| {
            const lo = @max(start, r.at);
            const hi = @min(end, r.at + r.len);
            if (lo < hi) try b.runs.append(a, .{ .at = base + (lo - start), .src = r.src + (lo - r.at), .len = hi - lo });
        }
        try b.text.appendSlice(a, c.buf[start..end]);
    }
    fn buf(b: *Buf, a: Allocator, o: Buf) !void {
        const base: u32 = @intCast(b.text.items.len);
        for (o.runs.items) |r| try b.runs.append(a, .{ .at = r.at + base, .src = r.src, .len = r.len });
        try b.text.appendSlice(a, o.text.items);
    }
    fn multiLine(b: Buf) bool {
        return std.mem.indexOfScalar(u8, b.text.items, '\n') != null;
    }
    fn of(a: Allocator, str: []const u8) !Buf {
        var b: Buf = .{};
        try b.s(a, str);
        return b;
    }
};

const MapEntry = struct { gen_line: u32, gen_col: u32, src: u32, len: u32 };

/// `k => c`: an arm of a match on the use number, with the runs of `c` (the line map).
fn armBuf(a: Allocator, k: usize, c: Buf) !Buf {
    var b: Buf = .{};
    try b.f(a, "{d} => ", .{k});
    try b.buf(a, c);
    return b;
}

/// The output file: lines with tab indentation, and the line map.
const Out = struct {
    text: std.ArrayList(u8) = .empty,
    map: std.ArrayList(MapEntry) = .empty,
    line: u32 = 1,

    /// Write `b` line by line, each non-empty line after `indent` tabs.
    fn lines(o: *Out, a: Allocator, indent: usize, b: Buf) !void {
        const t = b.text.items;
        var p: usize = 0;
        while (true) {
            const nl = std.mem.indexOfScalarPos(u8, t, p, '\n') orelse t.len;
            if (nl > p) try o.text.appendNTimes(a, '\t', indent);
            for (b.runs.items) |r| if (r.at >= p and r.at < nl or (r.at == p and nl == p)) {
                try o.map.append(a, .{ .gen_line = o.line, .gen_col = @intCast(indent + (r.at - p) + 1), .src = r.src, .len = r.len });
            };
            try o.text.appendSlice(a, t[p..nl]);
            try o.text.append(a, '\n');
            o.line += 1;
            if (nl >= t.len) break;
            p = nl + 1;
        }
    }
    fn ln(o: *Out, a: Allocator, indent: usize, str: []const u8) !void {
        try o.lines(a, indent, try Buf.of(a, str));
    }
};

// ---- statements of a handler (4.5) ----

/// A piece of Roc text: in the file (`mapped`) or made by boink (`bind:`). Text that boink
/// made can hold pieces of the file: `runs` maps them (`Gen.spliceBuf`).
const Code = struct {
    buf: []const u8,
    start: u32,
    end: u32,
    toks: []const lex.Tok,
    mapped: bool,
    runs: []const Run = &.{},
    fn text(c: Code) []const u8 {
        return c.buf[c.start..c.end];
    }
    /// The position in the file of `c.buf[at]`, or null when boink made it.
    fn srcAt(c: Code, at: u32) ?u32 {
        if (c.mapped) return at;
        for (c.runs) |r| if (at >= r.at and at < r.at + r.len) return r.src + (at - r.at);
        return null;
    }
    /// The tokens `toks` of `c` (a slice of `c.toks`) as a `Code` of the same text.
    fn sub(c: Code, toks: []const lex.Tok) Code {
        return .{ .buf = c.buf, .start = toks[0].start, .end = toks[toks.len - 1].end, .toks = toks, .mapped = c.mapped, .runs = c.runs };
    }
};

const Target = struct { root: []const u8, path: []const []const u8, pos: u32 };

/// A write: `path = expr`, the path rooted at a template name.
const Write = struct { target: Target, rhs: Code };

/// A leaf of a handler body: a form Roc lacks, which boink lowers (docs/BOINK_HANDLER_BODIES.md
/// 3.1). The rest of the body is Roc, copied.
const Leaf = struct {
    kind: union(enum) {
        write: Write,
        model: Code,
        drop: Target,
        select: u32, // position
    },
    /// Its tokens in `Body.toks`, `first` to `end` (exclusive); 0 and 0 for `bind:`.
    first: u32 = 0,
    end: u32 = 0,
    pos: u32,
    run: u32 = 0,
};

/// A run: leaves in one statement group with only statements that open no group (locals,
/// effects) between them (3.2). `arm`: its number among the runs of nested groups, V's arm
/// (docs/BOINK_RUN_WRITES.md 3.1); null for a run of the body's own group (the base).
const BodyRun = struct { first: u32, len: u32, arm: ?u32 };

/// A handler body: a Roc block with leaves (3.2).
const Body = struct {
    buf: []const u8,
    /// Its tokens without `;` (the token after one has `semi`); empty for `bind:`.
    toks: []const lex.Tok,
    mapped: bool,
    /// Its span in `buf`; comments after the last token are in it.
    start: u32,
    end: u32,
    leaves: []Leaf,
    runs: []BodyRun,
    /// The free names of the copied text and of the right sides of the leaves, in order;
    /// Roc's binders are skipped, the targets of writes are not in it.
    uses: []lex.Use,
    /// A `name!` call anywhere in the body.
    effect: bool = false,
    /// Every statement is a leaf of the body's own group: no control flow, local or effect.
    flat: bool = true,
    /// For each token: the start of its statement, where boink may write lines before it
    /// (a statement of a statement group; for a `match` branch, the `match`).
    hoist: []const u32 = &.{},
};

// ---- scopes (5.4) ----

const BindKind = union(enum) {
    field: []const u8,
    model,
    item: u32, // each id
    index: u32, // each id
    selected: u32, // each id with `select=`
    /// The handler's parameter (`|e|`, 4.5): a Roc expression of `ev` (`{ev}` in a schema `value`), or "" for `ev`.
    event: []const u8,
    /// The handler's `Ctx`: of the root (null) or zoomed to the item of an each.
    ctx: ?u32,
    prop: []const u8, // component prop
    /// `{@const}`, `{#key e as k}`, a snippet argument that is not a path.
    /// `each_from`: the eaches entered after this index read its fields
    /// (null: none, for `{#key as}`, whose block remounts when `e` changes).
    /// `pay`: a payload name of a `{#match}` case (JF5, `Gen.pays`), whose code is its accessor call.
    /// `pat`: a name of the pattern of an `{#each}` (IT1), whose id it is: read-only.
    const_: struct { code: Code, scope_len: usize, each_from: ?usize, pay: ?u32 = null, pat: ?u32 = null },
    /// A snippet argument that is a path: reads and writes go to the path.
    alias: struct { root: []const u8, path: []const []const u8, scope_len: usize },
    /// The value of an `{#await}` part (`{:then v}`, `{:catch e}`, AW3): part id. Constant in
    /// the part's tables, whose functions take it (`boink_v{id}`).
    part: u32,
    /// A slot argument in the content of a use (C4): its number in `Gen.args`. Read-only; the
    /// content's functions read it from `boink_cn`, and a hole that reads it reads what its use
    /// reads (`argBits`).
    arg: u32,
    /// An item of the template's `<script module>` (DS4): a constant of the module's type
    /// block, read as `T.name` (`T` is the module). It reads no model field.
    module_item: []const u8,
    /// The start of a snippet body: names below it are not visible (lexical scope).
    barrier,
};

const Binding = struct { name: []const u8, kind: BindKind };

/// A `{#match}` (JF5): its block, as the two passes find it.
const MatchInfo = struct { m: *const parse.Match, ty: ?[]const u8 };

/// A payload name of a `{#match}` case: its accessor `boink_pay_M_C_name` is emitted when a
/// hole reads it (`used`), its updater `boink_payover_M_C_name` when a write goes through
/// it (`used_over`), `boink_pay_or_M_C_name` when an act reads it (`used_or`). `writable`: a
/// name bound directly as a tag argument (`tags`: the label segments, `Loaded.1`) of a
/// match on a model path (`place`); else `why` names the reason it is read-only.
const PayInfo = struct {
    match: u32,
    case: u32,
    name: []const u8,
    at: u32 = 0,
    place: ?Place = null,
    writable: bool = false,
    why: []const u8 = "",
    tags: []const []const u8 = &.{},
    used: bool = false,
    used_over: bool = false,
    used_or: bool = false,
};

/// A case around the node being lowered (JF5): its acts start with a case guard.
const CaseRef = struct { match: u32, case: u32, scope_len: usize };

/// A place in the model: a field, an item or the model, then a path. `part`: the value of
/// an `{#await}` part (its id), the source of a read-only `{#each}` (AW6.4); a write to it
/// is an error.
const Place = struct {
    /// `payload`: a writable payload name of a `{#match}` case (JF5, `Gen.pays`).
    /// `arg`: a slot argument in the content of a use (C4, `Gen.args`).
    /// `iter`: the list that the `{#each}` with this id makes from its source (IT1: a value with
    /// `iter` that is not a List path), read-only.
    root: union(enum) { field: []const u8, item: u32, model, part: u32, payload: u32, arg: u32, iter: u32 },
    path: []const []const u8,

    fn eql(x: Place, y: Place) bool {
        const same_root = switch (x.root) {
            .field => |f| y.root == .field and std.mem.eql(u8, y.root.field, f),
            .item => |k| y.root == .item and y.root.item == k,
            .model => y.root == .model,
            .part => |k| y.root == .part and y.root.part == k,
            .payload => |k| y.root == .payload and y.root.payload == k,
            .arg => |k| y.root == .arg and y.root.arg == k,
            .iter => |k| y.root == .iter and y.root.iter == k,
        };
        if (!same_root or x.path.len != y.path.len) return false;
        for (x.path, y.path) |p, q| if (!std.mem.eql(u8, p, q)) return false;
        return true;
    }
};

/// A name that the pattern of an `{#each}` binds (IT1): where it is, and its access path from the item.
/// `lam`: the pattern of the name alone when a tuple is on its way ("": read the path).
const PatName = struct { name: []const u8, start: u32, path: []const u8, lam: []const u8 = "" };

const EachInfo = struct {
    node: *const parse.Each,
    depth: u32,
    /// The item name; for a pattern each (IT1) the hidden name `boink_ei<id>` of the whole item.
    item_name: []const u8,
    index_name: ?[]const u8 = null,
    src: Place,
    /// IT1: the source of an iterated each (a value with `iter` that is not a List path), the
    /// bindings of its reads (`iter_b`), and the pattern after `as` with the names it binds.
    iter: ?Code = null,
    iter_b: []const Gen.Bound = &.{},
    pat: ?parse.Expr = null,
    pat_names: []const PatName = &.{},
    /// In content for a dynamic slot (C4): the each depth at the content's top. Its env
    /// entry is at `boink_cn.k` plus its depth below that top.
    cn_top: ?u32 = null,
    /// `{#each xs.keep_if(f) ...}`: `f`. The keys hole gives indexed keys (5.12).
    keep: ?Code = null,
    sel: ?Place = null, // `select={path}`
    /// `window={path}` (a windowed list, docs/TEMPLATES_DESIGN.md 5.13): a root field path,
    /// when the schema's window mode is `lift`. Mode `host` keeps it null: the each lowers
    /// as a plain keyed each (`lowerEach`).
    win: ?Place = null,
    outer: std.ArrayList([]const u8) = .empty,
    outer_pos: std.ArrayList(u32) = .empty, // the first read of each outer field
    /// EL1 (docs/TEMPLATES_DESIGN.md 5.5): the places that its items read, or write and that
    /// overlap its list, and that do not go through its item (`throughItem`): its own list by
    /// name, an item of an each around it, another path of its root field. No outer field
    /// covers them. A write of one visits every item (`each_with`). `watch_pos`: the first
    /// of each. `watch_all`: the first read with no place (a prop, `model` alone), so all.
    watch: std.ArrayList(Place) = .empty,
    watch_pos: std.ArrayList(u32) = .empty,
    watch_all: ?u32 = null,
    /// EL1: its key reads a place that overlaps its list, not through its item (`xs.len()`):
    /// a change of the list changes the key of every item, so no stored mark and no drop self.
    key_list: bool = false,
    used_item: bool = false,
    used_over: bool = false,
    used_drop: bool = false,
    used_sel: bool = false,
    used_select: bool = false,
    used_zoom: bool = false, // a `Ctx` handler in the item: `boink_zoom_K`
    item_type: ?[]const u8 = null,
    list_type: ?[]const u8 = null,
    /// The item fields its key reads (`t.id` in `(t.id)`); `key_whole`: the key reads the
    /// item as a whole. A write of another field of the item keeps the list (W6, `xs[].f`).
    key_item: std.ArrayList([]const u8) = .empty,
    key_whole: bool = false,
    /// IX1 (docs/BOINK_WRITES.md 3.3): a hole of its items reads its index (`ix_self`), or
    /// the index of an each around it (`ix_outer`, this each is between them). The each
    /// gets the index mark (`# /rows#`, `# ^`), so the host refreshes those holes when the
    /// items shift. A handler that reads the index sets neither: it reads the env when it runs.
    ix_self: bool = false,
    ix_outer: bool = false,
};

const Table = enum(u3) { texts, keys, acts, acts_with, helper, none };

/// Content of a use for a dynamic slot (C4, `scope.Slot.dynamic`): its functions take
/// `boink_cn`, its eaches index the env from `boink_cn.k`. `top`: the each depth at its top;
/// `arg`: its number among the contents with arguments (`boink_cn.a<arg>`), or null.
const CnFrame = struct { top: u32, arg: ?u32 };

/// A slot argument (C4): content `c` (`boink_cn.a<c>`), parameter `pos` (`.p<pos>`), its name.
const SlotArg = struct { c: u32, pos: u32, name: []const u8 };

/// What a use reads (C4c): the places of its binds (CB1) and the bindings of its props. The arguments of
/// its slots are made from these alone.
const UseReads = struct { binds: []const Place = &.{}, props: []const []const Gen.Bound = &.{} };
const n_tables = 6;

const Arm = struct {
    /// The read set of a hole (5.11): a bit for each model field it reads; ALL_FIELDS: unknown.
    deps: u64 = 0,
    loc: u32,
    what: []const u8,
    also: std.ArrayList(u32) = .empty,
    lines: []const Buf,
    result: Buf,
    key: []const u8,
    /// A pure act with arms: it returns its arm mask, `$boink_a` (`Gen.acts_mask`).
    mask: bool = false,
    /// A guarded act with a mask (JF5, `guardAct`): its result is the pair already.
    pair: bool = false,
    /// `boink explain`: a note on its row (the keys of a marked each, IX1).
    note: []const u8 = "",
    /// `boink explain`: the script function that makes its read set all ("": none).
    why: []const u8 = "",
    /// The `{:then}` or `{:catch}` part it is in (AW3): its table is that part's
    /// (`boink_texts_p{part}`), whose function takes the values of the part and of the
    /// parts around it. null: the module's tables.
    part: ?u32 = null,
    /// A component's act: the mask of its write modes, the `modes` of the bindable props it
    /// writes (`Gen.bindModes`); null: none.
    modes: ?[]const u8 = null,
};

/// An `{#await}` block (docs/BOINK_TASK_WRITES.md 4.1, step AW3).
const AwaitInfo = struct {
    pos: u32,
    /// The key hole: `key=`, or the values of the model names the task reads.
    key: u32,
    explicit_key: bool,
    /// The task function's prelude and code (`boink_task_{id}`), and whether it reads `m`.
    task_lines: []const Buf,
    task: Code,
    /// Its parts (ids in `Gen.parts`), and the part it is in (null: none).
    then_: ?u32 = null,
    catch_: ?u32 = null,
    outer: ?u32,
    /// For `boink explain`: what the key reads.
    key_deps: u64 = 0,
    /// The task reads an `{#each}` item, its index or `selected` (AW6.2): its prelude reads them
    /// from the `m, env, d` of the start (the host's call), and the default key has the item paths.
    item: bool = false,
    /// Its pending part (the child of op 17), for the nesting rule in a component (`readsUse`).
    pending: ?*VNode = null,
};

/// A `{:then v}` or `{:catch e}` part of an await (AW3).
const PartInfo = struct {
    await_: u32,
    then_: bool,
    pos: u32,
    /// The part around it, for a nested await (its value is a parameter too).
    outer: ?u32,
    /// The eaches around the await (AW12): the depth of `each_stack` at the part. The part
    /// is in their item's block, so `enclosingBits` leaves their lists out in the part.
    each_base: u32 = 0,
    tree: VNode = .{ .text = "\"\"" },
};

/// A top-level definition boink writes for a component use or a selection list.
const Helper = struct { comment: []const u8, text: Buf };

// ---- the view IR (5.7) ----

/// A handler: its event, mode, arm and table.
/// `drop_self`: its statements only drop the item of the innermost `{#each}`, whose
/// source is a path (a stored list, shown index for index): the op has `n` 1 (the view,
/// mode bit 8), and the host frees the item without a keys call (docs/BOINK_WRITES.md 3.3).
/// `arms`: the V tokens after the static set in the op's `b` (`#b0 #7`), "" for none.
/// A `ctx.at(...).run!(t)`, `.latest!(k, t)` or `.first!(k, t)` call in a handler body, by token: `ctx`, the
/// `)` of `at`, the first token of `t`, the `)` of the call; `helper`: its `boink_at_N`.
const AtSite = struct { ctx: usize, close: usize, arg: usize, end: usize, helper: u32 };

/// `writers`: the writer tokens of its `ctx.at` tasks (`>/hits >/busy+/error`, X2b), "" for none.
/// `window`: a window move (the scroll and pin handlers of a windowed each): the op has
/// `n` 2 (the view, mode bit 16), and the rows its refresh mounts or unmounts play no
/// animation (docs/ANIMATION_DESIGN.md 4.7).
/// `prevent`, `stop`: the handler modifiers `|prevent` and `|stop` (JF4): mode bits 32 and
/// 64 of the `On`, op `n` bits 4 and 8.
/// `capture`, `samples`, `lock` (EV1): `|capture`, a handler that reads the samples of a
/// move (schema `when_read`), `|lock`: mode bits 128, 256 and 512, op `n` bits 16, 32, 64.
const HRef = struct { event: []const u8, mode: u8, idx: u32, with: bool, deps: u64 = ALL_FIELDS, drop_self: bool = false, arms: []const u8 = "", writers: []const u8 = "", window: bool = false, prevent: bool = false, stop: bool = false, capture: bool = false, samples: bool = false, lock: bool = false };

/// A read or write set with every field (also: more than 64 fields, or unknown).
const ALL_FIELDS: u64 = 0xFFFF_FFFF_FFFF_FFFF;

/// An attribute of an element.
const AttrIR = union(enum) {
    static: struct { name: []const u8, lit: []const u8 }, // `lit`: a Roc string literal
    hole: struct { kind: u8, name: []const u8, idx: u32 },
    on: HRef,
    /// A static directive: the Roc call that gives the `Static` (`Anim.intro(...)`).
    call: Buf,
};

/// The content a component use gives to one slot (JF7): its roots, null when it gives none.
/// `dyn`: the slot is dynamic (C4): its content is a function of the arguments (`arg`: its
/// place `a<arg>` in `boink_cn`, `nargs` of them) and the env depth.
const Give = struct { name: []const u8, roots: ?[]VNode, dyn: bool = false, arg: ?u32 = null, nargs: u32 = 0 };

const VNode = union(enum) {
    /// `pos`: the start of its tag (for `boink explain`; 0 for a `tbody` the builder adds).
    el: struct { tag: []const u8, attrs: []const AttrIR, kids: []VNode, pos: u32 = 0 },
    text: []const u8, // a Roc string literal: `View.text(<it>)`
    text_of: u32,
    show: struct { hole: u32, kid: *VNode },
    /// `stored`: it shows a root field index for index; the op list puts the stored mark
    /// before it (op 7, `n` 1, `a` "=", W5), so the host applies edit reports to it.
    /// `ix`: the labels of its index mark (IX1: `# /rows#`, `# ^`), "" for none; the mark is a
    /// label scope right before the stored mark (or the each).
    /// `edges`: a windowed each's edges hole (`Lift.window_edges`), under a window mark (MC4b).
    /// `list`: the root field of a stored each (PF3: its stored mark has the field table of
    /// the list's reporting maps), "" for none.
    each: struct { keys: u32, by: ?struct { kind: u8, hole: u32 }, kid: *VNode, stored: bool = false, ix: []const u8 = "", edges: ?u32 = null, list: []const u8 = "" },
    /// `wrap`: the place switch of a windowed each (`Switch` kind 3, EI1).
    switch_: struct { hole: u32, branches: []VNode, wrap: bool = false },
    key: struct { hole: u32, kid: *VNode },
    /// `labels`: the paths it reads and writes at its place (W3), split by a space, for a
    /// label scope around its ops; "": all.
    raw: struct { buf: Buf, labels: []const u8 = "" }, // a plain Roc view, lowered at run time in the op list
    /// A component use: `Tag.view(...)`, `Tag.ops(...)`. `give`: when the component renders
    /// slots (JF7), the content for each of them, and `view` and `ops` are open: the slot
    /// record and the rest of the call are written with the op list and the view.
    comp: struct { view: Buf, ops: Buf, labels: []const u8 = "", base: ?[]const u8 = null, give: ?[]const Give = null },
    /// A slot render in a component (JF7): the slot's number in `Gen.own_slots`; `root` when
    /// it is not a child of an element (one root, or the fallback, or an empty text).
    /// `site`: a render of a dynamic slot (C4), its number in `Gen.slot_sites`.
    slot: struct { idx: u32, root: bool, fallback: ?[]VNode, site: ?u32 = null },
    /// A subscription; with `key`, a task node under a `Switch` on the key hole.
    sub: struct { kind: []const u8, arg: []const u8, on: HRef, key: ?u32 },
    /// An `{#await}` (AW3): its id in `Gen.awaits`, the pending part (op 17's child).
    await_: struct { id: u32, pending: *VNode },
    /// FM14: the check note of a form (`View.note(...)`), in the view only: no op, no hole.
    /// `root`, `path`: the form as a model field (`boink_m.root.path`), `text` its name.
    note: struct { text: []const u8, root: []const u8, path: []const []const u8 },
};

/// The name the template binds itself (4.4): the model. The other names of the generated
/// code start with `boink_`. A handler names its event data and its `Ctx` with its own
/// parameters `|e, ctx|` (4.5, 4.5.1), so `event` and `ctx` are not among them.
const reserved = [_][]const u8{"model"};
/// The name a `bind:` handler binds its event data to (the user writes no body there).
const bind_event = "boink_bound";
/// The name of the `Ctx` in a body that boink makes (FM3: the focus effect of a form).
const syn_ctx = "boink_c";

/// FM3: what boink adds to a handler (`Gen.handler`): leaves that run first in the act of
/// an attribute's handler (`pre`: a field's touch merged into its own `onblur`), or, with no
/// attribute, the act's own body (`body`) with its place, its word for `boink explain` and
/// whether it has the `Ctx` (`ctx`, named `syn_ctx`).
const Syn = struct { pre: ?Body = null, body: ?Body = null, pos: u32 = 0, what: []const u8 = "", ctx: bool = false };
/// Names that the generated code had before GN1 (the model `m`, ...; in a component `scope` and
/// `props`): read with no binding, one of them is the error RESERVED NAME, which names the right
/// form. Any other name read with no binding is the error NOT IN SCOPE (UB1).
const unbound = [_][]const u8{ "m", "env", "d", "ev" };
const unbound_component = [_][]const u8{ "scope", "props" };

const shape_ops = [_][]const u8{ "append", "prepend", "concat", "keep_if", "drop_if", "drop_at", "drop_first", "drop_last", "sort_with", "sort_by", "swap", "insert" };

/// A statement `xs = xs.op(args)` (or `xs = []`) that edits a list, and the report it
/// gives (docs/BOINK_WRITES.md 3.4, W5). `swap`, `insert`, `update` and `set` give a
/// `Try` in Roc: as statements boink checks the bounds first, and an index out of range
/// leaves the list as it was.
const EditOp = enum {
    append,
    prepend,
    concat,
    drop_at,
    swap,
    insert,
    update,
    set,
    clear,
    /// PF E3: a reporting map (`Ctx.edit_map!`): `patch <mask> <indexes>`, the mask over the
    /// field table of the list's stored eaches (`MapTable`). Only for an item type that boink
    /// can compare (`comparable`); else the statement is a plain write.
    map,
    map_with_index,
    /// PF E5.1: a reporting filter (`Ctx.edit_keep_if!`): `remove` or `keep` with indexes.
    keep_if,
    drop_if,

    fn arity(op: EditOp) usize {
        return switch (op) {
            .clear => 0,
            .append, .prepend, .concat, .drop_at, .map, .map_with_index, .keep_if, .drop_if => 1,
            .swap, .insert, .update, .set => 2,
        };
    }
    /// The Roc function gives a `Try`: the statement is valid only as an edit.
    fn isTry(op: EditOp) bool {
        return switch (op) {
            .swap, .insert, .update, .set => true,
            else => false,
        };
    }
};

const EditForm = struct { op: EditOp, args: []const Code };

fn inList32(list: []const u32, x: u32) bool {
    for (list) |y| if (y == x) return true;
    return false;
}

fn inList(list: []const []const u8, s: []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, x, s)) return true;
    return false;
}

pub const Options = struct {
    file: []const u8, // TodoMvc.boink
    module: []const u8, // TodoMvc
    /// `boink explain` (W3): also give the read and write labels of each part.
    explain: enum { none, text, json } = .none,
    /// The frontend schema: elements, attributes, directives, subscriptions.
    schema: *const Schema = &schemam.html,
    /// V's run reports (docs/BOINK_RUN_WRITES.md 3.2, 15): each arm of an act sets its bit in
    /// the act's mask, the act reports it, and the op's `b` gets the `#b` and `#` tokens. On
    /// since boink 0.17.0 (V2), no command flag; off only in boink's own tests. A host without
    /// V1 reads token 0, the static set.
    arm_reports: bool = true,
    /// The sibling component templates (`Tag.boink` beside this one), for the slots of a
    /// component use (JF7, scope.zig `componentSlots`). Null: the slots are not checked.
    comps: ?scopem.Components = null,
    /// A plugin's map of this template (PL1, srcmap.zig): the template is the plugin's output
    /// and `upstream.source` (`Post.md`) its source. Each map line and each `# file:line:col`
    /// comment then names the plugin's source. Null: the template is the source.
    upstream: ?*const srcmap.Map = null,
    /// A route file (docs/TEMPLATES_DESIGN.md 4.6, "Pages and layouts", RT2): `routes/.../Page.boink` or
    /// `Layout.boink`, as the route scan gives it. Null: a template or a component.
    route: ?Route = null,
};

/// The role of a route file and the names it gets from its place in the `routes/` tree (RT2).
/// The template compiles as a component whose bindable props are the fields of its `Model`
/// (the router binds each one, `bind:likes={m.likes}`) and one per ancestor layout (that
/// layout's `Model`, `bind:root={layouts.root}`), and whose value props are `params` (when
/// its segments have parameters), `route : Route` and `nav : Router.Nav`. Its handlers may
/// take a `Ctx`: the root's, as at the top of an app template.
pub const Route = struct {
    role: Role,
    /// The Roc type of `params`, the record of the parameters of the file's segments
    /// (`{ id : U64 }`); "" when there are none (no `params`).
    params: []const u8 = "",
    /// The ancestor layouts, root first: the name of each one's state in this file (`root`,
    /// `posts`) and its module (`RoutesLayout`, `RoutesPostsLayout`). Not the layout itself.
    layouts: []const Layout = &.{},
    /// The type modules of the app that `params` names (`[slug=Slug]` gives `Slug`): imported
    /// with the file's own imports.
    types: []const []const u8 = &.{},

    pub const Role = enum { page, layout };
    pub const Layout = struct { name: []const u8, module: []const u8 };

    pub fn word(r: Route) []const u8 {
        return @tagName(r.role);
    }
};

/// What a route file defines in its `<script module>` (RT2), for the generated router (RT3):
/// `init` (from the params, or for the root layout from the flags, to its `Model`) and
/// `guard` (`Params, Layouts -> [Show, Redirect(Route)]`).
pub const RouteFns = struct { model: bool = false, init: bool = false, guard: bool = false };

/// `explain`: with `Options.explain`, the report of `boink explain`. `route`: for a route
/// file (`Options.route`), its `Model` and the functions its module script defines.
pub const Output = struct { roc: []const u8, map: []const u8, explain: []const u8 = "", route: RouteFns = .{} };

/// A handler or a label scope, for `boink explain`: where, what, its set (writes or labels).
/// `kind` and `len` for the leaves and runs of a handler body (`write`, `run`; the length of its text).
/// `text`: the row's text after its `what` in place of a set (PF3: a map statement's report).
const Explained = struct { pos: u32, what: []const u8, deps: u64, mode: []const u8 = "", verb: []const u8 = "", note: []const u8 = "", kind: []const u8 = "", len: u32 = 0, text: []const u8 = "" };

fn segsEql(x: []const []const u8, y: []const []const u8) bool {
    if (x.len != y.len) return false;
    for (x, y) |p, q| if (!std.mem.eql(u8, p, q)) return false;
    return true;
}

/// PF3: an item read of a stored each over root field `list`: `path` from the item.
const ItemRead = struct { list: []const u8, path: []const []const u8 };

/// PF3, `boink explain`: a reporting statement at `pos` on `list`; `why`: the reason it is a
/// plain write ("": it reports).
const MapSite = struct { pos: u32, list: []const u8, op: EditOp, why: []const u8 };

const NamePos = struct { name: []const u8, pos: u32 };

/// The scroll handler of a windowed each, for the attributes of its scroll box.
const PendingScroll = struct { box: *const parse.Element, on: HRef };

/// FM3: a `bind:` into the draft of a form, `F.draft.<rest>` with `F` declared `Form(...)`.
const FormBind = struct {
    /// The form as a write target here: its root name and path (`signup`, `f.form`).
    root: []const u8,
    path: []const []const u8,
    /// Its text (`signup`, `f.form`): the receiver of `edit`, `touch` and `issues`.
    text: []const u8,
    /// The key as a Roc `Str` expression: a literal, or `Str.join_with([...], ".")` with the
    /// key of each `{#each}` on the way (mapped to the file).
    key: Buf,
    /// The key with `*` for each `{#each}` key (`rows.*.label`): what FORM PATH matches.
    pattern: []const u8,
    /// The key's text when it has no `{#each}` key, else null.
    lit: ?[]const u8,
    /// A choice element (schema `form.choice`): the bind's own act touches it.
    choice: bool,
};

/// A key segment of a form bind: a field name, or the key of an `{#each}` (its id).
const FormSeg = union(enum) { lit: []const u8, key: u32 };

/// FM3: a form container around the node being lowered: the forms whose binds are in it
/// (each once: its text and its form bind for the effect), and its buttons with no `type`
/// and its `type="reset"` elements (BUTTON TYPE, RESET), by position.
const FormScope = struct {
    forms: std.ArrayList(FormBind) = .empty,
    untyped: std.ArrayList(u32) = .empty,
    resets: std.ArrayList(u32) = .empty,
};

/// FM3: the key pattern of a form bind (`signup`, `rows.*.label`) and where it is.
const FormKey = struct { form: []const u8, pattern: []const u8, pos: u32 };

// ---- the arg of a static directive (docs/ANIMATION_ENGINES.md 5.1, step E5) ----

/// The names that the arg of a static directive can be, besides the schema's pattern.
pub const ArgNames = struct {
    /// Top-level names of the `<script>`: top-level Roc in the generated file.
    script: []const []const u8 = &.{},
    /// Names of the `<script module>`: members of the generated module, `Module.name`.
    module_script: []const []const u8 = &.{},
    /// The generated module (`Sheet`).
    module: []const u8 = "",
    /// The names of the `import X exposing [a, b]` lines of the scripts, and the line's `X`.
    exposed: []const Exposed = &.{},
};
pub const Exposed = struct { name: []const u8, from: []const u8 };

/// The Roc text around the arg (`pre` arg `post`), and where the name came from, for
/// `boink explain`: `<script>`, `<script module>`, `import X`, `qualified`, or the module of
/// the schema entry (`html.Anim`; `schema` when it names none).
pub const ResolvedArg = struct { pre: []const u8, post: []const u8, from: []const u8 };

/// The search order of R1 (docs/ANIMATION_ENGINES.md 5.1): a `<script>` name, an
/// `import ... exposing` name, a qualified arg (`Spin.spin`), the schema entry's `arg`
/// pattern (`Anim.{arg}`). A script name shadows a built-in of the same name. In each case
/// the arg is a function of an options record; the value rule does not change.
pub fn resolveArg(d: *const schemam.Directive, arg: []const u8, n: ArgNames) ResolvedArg {
    if (inList(n.script, arg)) return .{ .pre = "", .post = "", .from = "<script>" };
    if (inList(n.module_script, arg)) return .{ .pre = n.module, .post = "", .from = "<script module>" };
    for (n.exposed) |x| if (std.mem.eql(u8, x.name, arg)) return .{ .pre = "", .post = "", .from = x.from };
    if (std.mem.indexOfScalar(u8, arg, '.') != null) return .{ .pre = "", .post = "", .from = "qualified" };
    const parts = schemam.splitArg(d.arg);
    return .{ .pre = parts.pre, .post = parts.post, .from = if (d.module.len > 0) d.module else "schema" };
}

/// The arg names of a template's scripts (`compile`; the language server has its own scan).
pub fn argNames(a: Allocator, src: []const u8, module: []const u8, scripts: []const parse.Script, infos: []const parse.ScriptInfo) !ArgNames {
    var script: std.ArrayList([]const u8) = .empty;
    var module_script: std.ArrayList([]const u8) = .empty;
    var exposed: std.ArrayList(Exposed) = .empty;
    for (scripts, infos) |s, inf| {
        for (inf.names) |x| try (if (s.module) &module_script else &script).append(a, x.text(src));
        for (inf.imports) |line| try exposedNames(a, line, &exposed);
    }
    return .{ .script = script.items, .module_script = module_script.items, .module = try std.fmt.allocPrint(a, "{s}.", .{module}), .exposed = exposed.items };
}

/// The names a generated module defines for its app (`T.view`), also in scope in the module.
const module_names = [_][]const u8{ "view", "ops", "init!" };

/// `a` of `import "f" as a : Str` (a file embedded as a value), or null.
fn embedName(line: []const u8) ?[]const u8 {
    const t = std.mem.trim(u8, line, " \t");
    if (!std.mem.startsWith(u8, t, "import \"")) return null;
    const at = std.mem.indexOf(u8, t, " as ") orelse return null;
    var rest = std.mem.trimStart(u8, t[at + 4 ..], " ");
    if (std.mem.indexOfAny(u8, rest, " :")) |e| rest = rest[0..e];
    return if (rest.len > 0 and std.ascii.isLower(rest[0])) rest else null;
}

/// The names of `import X exposing [a, b]`, each with `import X`.
pub fn exposedNames(a: Allocator, line: []const u8, out: *std.ArrayList(Exposed)) !void {
    const key = " exposing [";
    const at = std.mem.indexOf(u8, line, key) orelse return;
    const close = std.mem.indexOfScalarPos(u8, line, at, ']') orelse return;
    const from = std.mem.trimEnd(u8, line[0..at], " ");
    var it = std.mem.splitScalar(u8, line[at + key.len .. close], ',');
    while (it.next()) |w| {
        const name = std.mem.trim(u8, w, " \t");
        if (name.len > 0 and (std.ascii.isLower(name[0]) or name[0] == '_')) try out.append(a, .{ .name = name, .from = from });
    }
}

/// A slot among the kids of an element (op 103): its number, and its fallback's root count.
const SlotKid = struct { idx: u32, fb: usize };

/// A content fold (JF7 C3): the arms its spec lists need, and the ops of the component uses
/// in them (`boink_kc`, `boink_kc1`, ...).
const Fold = struct { slot: bool = false, count: bool = false, dslot: bool = false, comps: std.ArrayList(Buf) = .empty };

/// A render of a dynamic slot (C4): the calls that give its arguments (`boink_arg_<site>_<k>`),
/// the each depth there and the top of the content for a dynamic slot it is in (its env
/// depth is from `boink_cn.k` there), the spec list of its fallback.
const SlotSite = struct { idx: u32, args: []const []const u8, depth: u32, cn_top: ?u32, fb_list: ?u32 = null };

pub const Gen = struct {
    fn attrKind(g: *const Gen, at: parse.Attr) AttrKind {
        return kindOf(g.opts.schema, at);
    }

    a: Allocator,
    src: []const u8,
    opts: Options,
    diag: *Diag,
    model: []const u8 = "Model",
    fields: []parse.Field = &.{},
    props: []parse.Field = &.{},
    aliases: []parse.Alias = &.{},
    /// The functions of `<script>`, whose reads of a parameter boink follows (`scanFns`).
    fns: []ScriptFn = &.{},
    /// In the task of an `{#await}`: no call is followed (its default key keeps the names).
    fn_whole: bool = false,
    /// The codes that one hole binds together with the code that `note` looks at (the parts
    /// of an attribute and of the directives that join with it, the conditions of an `{#if}`,
    /// the key and the filter of an `{#each}`): `noteModel` checks them all.
    group: []const Code = &.{},
    /// False in the key of an `{#each}`: `noteModel` does not permit `f(model)` there.
    model_calls: bool = true,
    component: bool = false,
    scope: std.ArrayList(Binding) = .empty,
    each_stack: std.ArrayList(u32) = .empty,
    /// IT1: the names of the pattern of an each whose keys hole binds its names (`addBound`
    /// leaves them out: they are parameters of the keys lambda).
    pat_skip: []const PatName = &.{},
    eaches: std.ArrayList(EachInfo) = .empty,
    each_counter: u32 = 0,
    /// `{#match}` blocks in the order of the walk (JF5), and the payload names of their cases.
    match_counter: u32 = 0,
    matches: std.ArrayList(MatchInfo) = .empty,
    pays: std.ArrayList(PayInfo) = .empty,
    case_stack: std.ArrayList(CaseRef) = .empty,
    /// The cases whose test `boink_has_M_C` an act guard calls.
    has_used: std.ArrayList([2]u32) = .empty,
    /// The act being lowered starts with a case guard, which binds `boink_csM` (`handler`).
    act_guard: bool = false,
    comp_counter: u32 = 0,
    /// The slots this component renders (JF7, `scope.componentSlots` of its own source).
    own_slots: []const scopem.Slot = &.{},
    /// The kid counts of the elements with a slot among their kids (op 103): for each, the
    /// slots and the root count of their fallbacks.
    slot_counts: std.ArrayList([]const SlotKid) = .empty,
    /// The spec lists that are content of a component use: each root has its own marks.
    content_lists: std.ArrayList(u32) = .empty,
    /// The depth of the content of component uses being lowered: 0 outside content (C3).
    content_depth: u32 = 0,
    /// The nodes being lowered are the top of a use's content: a list, so a slot render
    /// there (forwarding, C3) is not the root of a block.
    content_top: bool = false,
    /// The content fold whose spec list `specOf` builds: null outside content (C3).
    cur_fold: ?u32 = null,
    /// The content folds, one for each depth of content (`boink_kl`, `boink_kl1`, ...), so the
    /// fold of a use in content does not call itself (jf7-stack.md 8.6).
    folds: std.ArrayList(Fold) = .empty,
    /// The module's own lists (not a content fold's) have a slot (op 102), an element with
    /// a slot among its kids (op 103): the arms of `boink_list` (C3).
    list_slot: bool = false,
    list_count: bool = false,
    /// A slot render of this component has a fallback (or is a root: an empty text).
    slot_fallbacks: bool = false,
    /// The module has content for a dynamic slot: its functions take `boink_cn` (C4).
    cn: bool = false,
    /// The renders of dynamic slots of this component (C4).
    slot_sites: std.ArrayList(SlotSite) = .empty,
    /// The module's own lists have a render of a dynamic slot (op 104).
    list_dslot: bool = false,
    /// The views of the contents for dynamic slots (`boink_cv<n>`, C4).
    cv_fns: std.ArrayList(Buf) = .empty,
    /// The contents for dynamic slots being analysed or lowered, innermost last.
    cn_stack: std.ArrayList(CnFrame) = .empty,
    /// The snippets of contents with arguments, in order: their place is `a<n>` in `boink_cn`.
    arg_snips: std.ArrayList(*const parse.Snippet) = .empty,
    /// The reads of the use of each of them (C4c): the read set of its arguments.
    arg_uses: std.ArrayList(UseReads) = .empty,
    /// The slot arguments (`BindKind.arg`).
    args: std.ArrayList(SlotArg) = .empty,
    /// Emitting the view of dynamic content: `boink_cn` is a parameter there (C4).
    view_cn: ?[]const u8 = null, // the frame of the content the view is in (C4), as `name, `
    view_cn_n: u32 = 0,
    snippets: []const *const parse.Snippet = &.{},
    snip_stack: std.ArrayList([]const u8) = .empty,
    source_fields: std.ArrayList([]const u8) = .empty,
    key_fields: std.ArrayList([]const u8) = .empty,
    over_fields: std.ArrayList([]const u8) = .empty,
    /// The wrappers of `ctx.at` (`boink_at_N`, docs/BOINK_TASK_WRITES.md 3.2).
    at_helpers: std.ArrayList(Helper) = .empty,
    /// The `ctx.at` calls of the handler being rendered (`splice`).
    cur_at: []const AtSite = &.{},
    texts: std.ArrayList(Arm) = .empty,
    keys: std.ArrayList(Arm) = .empty,
    acts: std.ArrayList(Arm) = .empty,
    acts_with: std.ArrayList(Arm) = .empty,
    /// ST8: the `onproblem` handlers of `<boink:persist>`, the table `boink_problems`.
    problems: std.ArrayList(Arm) = .empty,
    helpers: std.ArrayList(Helper) = .empty,
    imports: std.ArrayList([]const u8) = .empty,
    names: std.ArrayList(NamePos) = .empty, // template names, checked against script names
    script_names: []const []const u8 = &.{}, // the definitions of the `<script>` sections
    script_module_names: []const []const u8 = &.{}, // the definitions of the `<script module>` sections
    /// The values the scripts' imports bring into scope: `import X exposing [a]`, `import "f" as a : Str`.
    imported: []const []const u8 = &.{},
    /// The names a static directive's arg can be (docs/ANIMATION_ENGINES.md 5.1).
    arg_names: ArgNames = .{},
    /// Why the last call of a script function on `model` in an item is not a field read (DS3).
    item_why: []const u8 = "",
    table: Table = .none,
    uses_env: [n_tables]bool = @splat(false),
    /// `d` without `env` (`Ctx.zoom(boink_ctx, boink_zoom_K, d)`): the parameters are `_env, d`.
    uses_d: [n_tables]bool = @splat(false),
    uses_scope: [n_tables]bool = @splat(false),
    uses_props: [n_tables]bool = @splat(false),
    uses_cn: [n_tables]bool = @splat(false),
    uses_ev: [n_tables]bool = @splat(false),
    uses_ctx: bool = false,
    used_str: bool = false,
    /// The parsed template, for the scope check of `boink explain` (`checkScope`).
    tree: []const parse.Node = &.{},
    /// The component tags lowered, for the check of `scope.componentsUsed` (`explain`).
    comp_tags: std.ArrayList([]const u8) = .empty,
    /// The `Switch` lambdas around the node being emitted (the view): an inner one names
    /// its key `boink_key1`, `boink_key2`, ..., so it does not shadow the outer `boink_key`.
    key_depth: u32 = 0,
    /// `boink_range`: a keys hole of a stored list reads a range (docs/BOINK_WRITES.md 3.3).
    used_range: bool = false,
    /// `boink_edited`: the list of a `swap`, `insert`, `update` or `set` statement (W5).
    used_list: bool = false,
    /// A pure act reports arms (V2, 15.1): the pure table returns `(Model, U64)`, the model
    /// and the act's arm mask (0: an act with no arm), and the op's act reports the mask.
    acts_mask: bool = false,
    /// The root fields that a stored each at depth 0 shows (W5): edit reports name them.
    stored_fields: std.ArrayList([]const u8) = .empty,
    /// The lists the handler being rendered changes only by edits it reports (`=path`).
    cur_edits: []const []const u8 = &.{},
    /// PF3: the item paths that the nodes in the items of a stored each read (`placeBits`),
    /// by list, in order of first read: the compare and the field table of a reporting map.
    item_reads: std.ArrayList(ItemRead) = .empty,
    /// PF4: set while the write set of a handler is computed (`writeBits`): a write of an item place
    /// (`drop(row)` writes the whole item) is no read of the item by a node, so it joins no `item_reads`.
    in_write_bits: bool = false,
    /// PF3: the lists that a root handler maps with a report (`boink_same_<list>`).
    map_fields: std.ArrayList([]const u8) = .empty,
    /// PF3, `boink explain`: the `map`, `map_with_index`, `keep_if` and `drop_if` statements.
    map_sites: std.ArrayList(MapSite) = .empty,
    /// PF3: the type walk over the script (`comparable`), made on first use.
    script_mod: ?*typewalk.Mod = null,
    script_text: []const u8 = "",
    e_counter: u32 = 0,
    used_flag: bool = false,
    used_join: bool = false,
    /// FM14: a form's check note (`boink_orphans`) is in the view.
    used_orphans: bool = false,
    /// `boink_static_spec`: a static directive in the op list.
    used_static: bool = false,
    /// The op specs of static directives, with their runs (`staticSpec`).
    spec_bufs: std.ArrayList(Buf) = .empty,
    /// For `boink explain`: the static directives.
    ex_statics: std.ArrayList(Explained) = .empty,
    // The op list (5.10): spec lists, switch branch tables, components and plain views in it.
    spec_lists: std.ArrayList([]const []const u8) = .empty,
    branch_tables: std.ArrayList(BranchT) = .empty,
    comp_ops: std.ArrayList(Buf) = .empty,
    raw_ops: std.ArrayList([]const u8) = .empty,
    op_cx: bool = false, // the op list uses the Ctx maker
    op_settle: bool = false, // the op list has an await (op 17): the ops take the settle
    /// The fresh locals of an act (`boink_r1`, ...: reads hoisted before a leaf, 3.3).
    r_counter: u32 = 0,
    /// The functions of the constants of this handler (`readOf`).
    act_consts: std.ArrayList(Buf) = .empty,
    /// The depth of `prelude` in `prelude` (the names of its blocks).
    own_depth: u32 = 0,
    /// The handler's parameter, when the act being rendered reads it.
    cur_params: std.ArrayList([]const u8) = .empty,
    /// The typed event of the handler being lowered (KE1, schema `event_values`), if any.
    cur_typed: ?*const schemam.EventValue = null,
    /// For `boink explain` and the language server: the leaves and runs of handlers.
    ex_leaves: std.ArrayList(Explained) = .empty,
    next_deps: u64 = ALL_FIELDS, // the read set of the next arm (`addArm`)
    /// Why `next_deps` is all, when a script function made it so (`boundWhy`).
    next_why: []const u8 = "",
    /// The label table of the module (W3): the paths of the model the masks name, a bit
    /// each in order of first use (`pathBit`).
    paths: std.ArrayList([]const u8) = .empty,
    /// For `boink explain`: the handlers and the label scopes of components and plain views.
    ex_handlers: std.ArrayList(Explained) = .empty,
    ex_scopes: std.ArrayList(Explained) = .empty,
    /// The view lowering (`Schema.lowering` `.view`, step DL): the labels of the label scope
    /// in effect where the view is being written, absolute (`/todos /dark`; `/`: all, the
    /// root); `used_scope`: the view has a scope (`boink_scope`).
    view_scope: []const u8 = "/",
    used_scope: bool = false,
    /// An op row of a windowed each (op 4 with `n` 1) carries its edges hole in `j` (MC4b).
    op_window: bool = false,
    /// AW5: the tree of an `{:then}` or `{:catch}` part is being written. The platform lowers
    /// a part from its view at the settle, so boink writes the labels into it, as in the
    /// view lowering: the part root has the scope `/@part` (no field write changes it), each
    /// node a scope of its read set, each direct text hole its own, each handler its labels.
    part_tree: bool = false,
    /// The element whose kids `lower` is lowering (null: the body of a block or the root),
    /// and the elements around the node being lowered: the scroll box of a windowed each.
    kids_of: ?*const parse.Element = null,
    el_stack: std.ArrayList(*const parse.Element) = .empty,
    /// FM10: the typed select whose options are being lowered (`option_value` holes), and the
    /// one that `lowerAttrs` of the element just found (the kids are lowered after it).
    opt_ctx: ?OptCtx = null,
    opt_next: ?OptCtx = null,
    /// The scroll handlers of windowed eaches, each for its scroll box (an element around
    /// the each), which `lower` appends to the box's attributes.
    pending_scroll: std.ArrayList(PendingScroll) = .empty,
    /// The `{#await}` blocks and their parts (AW3), and the part being lowered.
    awaits: std.ArrayList(AwaitInfo) = .empty,
    parts: std.ArrayList(PartInfo) = .empty,
    cur_part: ?u32 = null,
    /// The parts the analysis has entered, numbered as `lowerAwait` numbers them.
    an_parts: u32 = 0,
    /// FM3: the form containers (`<form>`) around the node being lowered, innermost last.
    form_scopes: std.ArrayList(FormScope) = .empty,
    /// FM3: the key of every form bind, for FORM PATH and FORM STATE.
    form_keys: std.ArrayList(FormKey) = .empty,
    /// FM3: `boink explain` rows of the form wiring (kind `form`).
    ex_forms: std.ArrayList(Explained) = .empty,

    fn fail(g: *Gen, pos: usize, title: []const u8, comptime fmt: []const u8, args: anytype) E {
        return g.diag.report(pos, title, fmt, args);
    }

    fn print(g: *Gen, comptime fmt: []const u8, args: anytype) ![]const u8 {
        return std.fmt.allocPrint(g.a, fmt, args);
    }

    /// `Foo.boink:line:col` of `pos`; through the upstream map, `Post.md:line:col` (a place
    /// it does not map stays at the plugin's output, `Post.boink`).
    fn locStr(g: *Gen, pos: usize) ![]const u8 {
        const lc = diagm.lineCol(g.src, pos);
        if (g.opts.upstream) |up| if (up.resolve(lc.line, lc.col)) |p|
            return g.print("{s}:{d}:{d}", .{ up.source orelse g.opts.file, p.line, p.col });
        return g.print("{s}:{d}:{d}", .{ g.opts.file, lc.line, lc.col });
    }

    const ExplainAt = struct { file: []const u8, lc: diagm.LineCol };

    /// The place of a row of `boink explain`: through the upstream map (PL1b), the plugin's
    /// source (`Post.md:25:18`); a place it does not map stays at the output, as `locStr`.
    fn explainAt(g: *const Gen, pos: usize) ExplainAt {
        const lc = diagm.lineCol(g.src, pos);
        if (g.opts.upstream) |up| if (up.resolve(lc.line, lc.col)) |p|
            return .{ .file = up.source orelse g.opts.file, .lc = .{ .line = p.line, .col = p.col } };
        return .{ .file = g.opts.file, .lc = lc };
    }

    /// The file a reader edits: the plugin's source, else the template.
    fn sourceName(g: *const Gen) []const u8 {
        if (g.opts.upstream) |up| if (up.source) |n| return n;
        return g.opts.file;
    }

    /// `Foo.boink:line` of the line of `pos`, through the upstream map as `locStr`.
    fn lineStr(g: *Gen, pos: usize) ![]const u8 {
        const lc = diagm.lineCol(g.src, pos);
        if (g.opts.upstream) |up| if (up.resolve(lc.line, 1)) |p|
            return g.print("{s}:{d}", .{ up.source orelse g.opts.file, p.line });
        return g.print("{s}:{d}", .{ g.opts.file, lc.line });
    }

    fn fieldType(g: *Gen, name: []const u8) ?[]const u8 {
        for (g.fields) |fl| if (std.mem.eql(u8, fl.name, name)) return fl.ty;
        return null;
    }

    fn isField(g: *Gen, name: []const u8) bool {
        return g.fieldType(name) != null;
    }

    fn isProp(g: *Gen, name: []const u8) bool {
        for (g.props) |p| if (std.mem.eql(u8, p.name, name)) return true;
        return false;
    }

    /// What a reserved name is in the generated code (AW8: the NAME CLASH hint).
    fn reservedRole(n: []const u8) []const u8 {
        const roles = [_][2][]const u8{
            .{ "model", "the model parameter of a handler" },
        };
        for (roles) |r| if (std.mem.eql(u8, r[0], n)) return r[1];
        return "a parameter";
    }

    /// A component whose handlers are pure: every component but a route file (RT2), whose
    /// handlers may take the root's `Ctx`.
    fn pureComponent(g: *const Gen) bool {
        return g.component and g.opts.route == null;
    }

    fn isReserved(g: *Gen, n: []const u8) bool {
        _ = g;
        return inList(&reserved, n);
    }

    /// A use of `name` that nothing binds (UB1): not a template name, a `<script>` definition,
    /// a value of an import (`import X exposing [a]`, `import "f" as a : Str`) or a name the
    /// generated module defines for the app, in code with no Roc binder (no lambda, `=>`,
    /// `for`, or a multi-line string that hides reads from the lexer), so no binder can be
    /// missed. A statement `... = e` binds what its left side names: in a hole any `=`; in a
    /// handler body, where `=` also writes, a left side that names `name`. Roc has no other
    /// lower-case names in scope (its builtins are in modules: `Str.concat`). Roc nightly
    /// 2026-11-15 crashed on such a name in the generated code (SIGSEGV in boxy_lowering,
    /// roc-lang/roc#13005) and gave no error; the pinned 2026-11-30 reports it ("Nothing is
    /// named ... in this scope"), at the generated line. This check gives the `.boink` place.
    fn checkUnbound(g: *Gen, name: []const u8, pos: u32, buf: []const u8, toks: []const lex.Tok, in_handler: bool) E!void {
        if (g.resolve(name) != null or inList(g.script_names, name) or inList(g.imported, name) or inList(&module_names, name)) return;
        // CTX1: `ctx` is no implicit name; the handler names its `Ctx` (4.5.1).
        if (in_handler and std.mem.eql(u8, name, "ctx") and !bindsName(buf, toks, name))
            return g.fail(pos, "HANDLER PARAMETER", "`ctx` is not bound: name the handler's `Ctx` as its second parameter, `{{|_, ctx| ...}}` (or `{{|e, ctx| ...}}` when it reads the event).", .{});
        // A handler's own statements (`drop(t)`, `select`), which boink lowers (4.5).
        if (in_handler and (std.mem.eql(u8, name, "drop") or std.mem.eql(u8, name, "select"))) return;
        // A label (`start: (busy, error)` of `ctx.at`, 4.8; a record field) names no value.
        for (toks, 0..) |t, i| if (t.start == pos and i + 1 < toks.len and toks[i + 1].kind == .colon) return;
        for (toks, 0..) |t, i| switch (t.kind) {
            .pipe, .fat_arrow => return,
            .eq => {
                if (!in_handler) return;
                var k = i;
                while (k > 0) {
                    k -= 1;
                    const l = toks[k];
                    if (l.kind == .lower and std.mem.eql(u8, buf[l.start..l.end], name)) return;
                    if (l.nl_before or l.semi) break;
                }
            },
            .lower => if (std.mem.eql(u8, buf[t.start..t.end], "for")) return,
            else => {},
        };
        if (toks.len > 0 and std.mem.indexOf(u8, buf[toks[0].start..toks[toks.len - 1].end], "\\\\") != null) return;
        if (std.mem.eql(u8, name, "m")) {
            // `m.count`: name the field.
            if (g.fieldAfter(buf, pos + 1)) |f| return g.fail(pos, "RESERVED NAME", "`m` is not bound here: the model is `model`. Read the field as `{s}` (or `model.{s}`).", .{ f, f });
            return g.fail(pos, "RESERVED NAME", "`m` is not bound here: the model is `model`, and a field is read by its name.", .{});
        }
        if (inList(&unbound, name) or (g.component and inList(&unbound_component, name)))
            return g.fail(pos, "RESERVED NAME", "`{s}` is not bound here: name a field, a `<script>` definition, an item or a `{{@const}}`.", .{name});
        // `scope.draft` in a root template: name the field.
        if (g.fieldAfter(buf, pos + @as(u32, @intCast(name.len)))) |f| return g.fail(pos, "NOT IN SCOPE", "Nothing is named `{s}` here. Read the field as `{s}` (or `model.{s}`).", .{ name, f, f });
        return g.fail(pos, "NOT IN SCOPE", "Nothing is named `{s}` here: name a field, a `<script>` definition, a value of an import, an item or a `{{@const}}`.", .{name});
    }

    /// The field of the model in `.f` at `buf[at..]`, or null.
    fn fieldAfter(g: *Gen, buf: []const u8, at: u32) ?[]const u8 {
        const after = buf[@min(buf.len, at)..];
        if (after.len < 2 or after[0] != '.') return null;
        var e: usize = 1;
        while (e < after.len and (std.ascii.isAlphanumeric(after[e]) or after[e] == '_')) e += 1;
        const f = after[1..e];
        return if (g.isField(f)) f else null;
    }

    fn addImport(g: *Gen, im: []const u8) !void {
        if (!inList(g.imports.items, im)) try g.imports.append(g.a, im);
    }

    // ---- usage of the generated parameters, per table ----

    fn markEnv(g: *Gen) void {
        g.uses_env[@backingInt(g.table)] = true;
    }
    fn markD(g: *Gen) void {
        g.uses_d[@backingInt(g.table)] = true;
    }
    /// The env and depth parameters of table `k`: `env, d`, `_env, d` or `_env, _d`.
    fn envParams(g: *Gen, k: usize) []const u8 {
        if (g.uses_env[k]) return "boink_env, boink_d";
        return if (g.uses_d[k]) "_boink_env, boink_d" else "_boink_env, _boink_d";
    }
    fn markScope(g: *Gen) void {
        g.uses_scope[@backingInt(g.table)] = true;
    }
    fn markProps(g: *Gen) void {
        g.uses_props[@backingInt(g.table)] = true;
    }
    fn markCn(g: *Gen) void {
        g.uses_cn[@backingInt(g.table)] = true;
    }
    /// Each `id` is in content for a dynamic slot, or over a slot argument (C4): its
    /// accessors take `boink_cn`.
    fn eachCn(g: *const Gen, id: u32) bool {
        const info = g.eaches.items[id];
        if (info.cn_top != null) return true;
        return switch (info.src.root) {
            .arg => true,
            .item => |j| g.eachCn(j),
            else => false,
        };
    }
    /// `scope, ` and `boink_cn, ` before the arguments of an accessor of each `id`.
    fn eachSa(g: *Gen, id: u32) ![]const u8 {
        if (!g.eachCn(id)) return g.sargs();
        g.markCn();
        if (!g.component) return "boink_cn, ";
        g.markScope();
        g.markProps();
        return "boink_step, boink_props, boink_cn, ";
    }
    /// The same for the item accessor. The item of an each over a slot argument comes from
    /// `boink_cn` alone (`argRead`), so its accessor takes no scope (C7).
    fn itemSa(g: *Gen, id: u32) ![]const u8 {
        if (!g.placeArg(g.eaches.items[id].src)) return g.eachSa(id);
        g.markCn();
        return "boink_cn, ";
    }
    /// The env index of the item of each `id`: in content for a dynamic slot, from
    /// `boink_cn.k` (C4); else at its depth.
    fn eachIdx(g: *Gen, id: u32) ![]const u8 {
        const info = g.eaches.items[id];
        const t = info.cn_top orelse return g.envIdx(info.depth);
        g.markEnv();
        g.markCn();
        const j = info.depth - t;
        return if (j == 0) "boink_env.get(boink_d + boink_cn.k) ?? 0" else g.print("boink_env.get(boink_d + boink_cn.k + {d}) ?? 0", .{j});
    }
    fn resetHelper(g: *Gen) void {
        const k = @backingInt(Table.helper);
        g.uses_env[k] = false;
        g.uses_d[k] = false;
        g.uses_scope[k] = false;
        g.uses_props[k] = false;
        g.uses_cn[k] = false;
        g.uses_ev[k] = false;
    }

    /// `step, props, ` before the arguments of an accessor in a component: an item reads its
    /// list through a bindable prop or a prop, and its env index above the use's step.
    fn sargs(g: *Gen) []const u8 {
        if (!g.component) return "";
        g.markScope();
        g.markProps();
        return "boink_step, boink_props, ";
    }

    /// The read of field `f`: `m.f`, or in a component, where each field is a bindable prop
    /// (CB1), its `get`: `(props.f.get)(m, env, d)`.
    fn fieldGet(g: *Gen, mv: []const u8, f: []const u8) ![]const u8 {
        if (!g.component) return g.print("{s}.{s}", .{ mv, f });
        g.markProps();
        g.markEnv();
        return g.print("(boink_props.{s}.get)({s}, boink_env, boink_d)", .{ f, mv });
    }

    fn envIdx(g: *Gen, depth: u32) ![]const u8 {
        g.markEnv();
        if (g.component) {
            g.markScope();
            return if (depth == 0) "boink_env.get(boink_d + boink_step) ?? 0" else g.print("boink_env.get(boink_d + boink_step + {d}) ?? 0", .{depth});
        }
        return if (depth == 0) "boink_env.get(boink_d) ?? 0" else g.print("boink_env.get(boink_d + {d}) ?? 0", .{depth});
    }

    /// The `boink_cn` argument of a wrapper in the view (C4): the parameter in the view of
    /// dynamic content, the default `boink_cn0` elsewhere; nothing without dynamic content.
    fn cnArg(g: *const Gen) []const u8 {
        if (!g.cn) return "";
        return g.view_cn orelse "boink_cd, ";
    }

    fn tRef(g: *Gen, i: u32) ![]const u8 {
        if (g.texts.items[i].part) |p| return g.print("|boink_m, boink_env, boink_d| boink_texts_p{d}({d}, {s}{s}, boink_m, boink_env, boink_d)", .{ p, i, g.partSp(), try g.partArgs(try g.partChain(p)) });
        return if (g.component) g.print("boink_t(boink_step, boink_props, {s}{d})", .{ g.cnArg(), i }) else g.print("boink_t({s}{d})", .{ g.cnArg(), i });
    }
    fn kRef(g: *Gen, i: u32) ![]const u8 {
        if (g.keys.items[i].part) |p| return g.print("|boink_m, boink_env, boink_d| boink_keys_p{d}({d}, {s}{s}, boink_m, boink_env, boink_d)", .{ p, i, g.partSp(), try g.partArgs(try g.partChain(p)) });
        return if (g.component) g.print("boink_k(boink_step, boink_props, {s}{d})", .{ g.cnArg(), i }) else g.print("boink_k({s}{d})", .{ g.cnArg(), i });
    }

    /// `scope, props, ` before the part values in a component (AW6.3): the part's tables, view,
    /// task and start take them, as the component's own functions do.
    fn partSp(g: *const Gen) []const u8 {
        return if (g.component) "boink_step, boink_props, " else "";
    }

    /// `step, props, ` at the head of an accessor of a component with body `body`, each `_`
    /// when the body does not read it (an item of a part value reads no prop).
    fn compHead(g: *Gen, body: []const u8) ![]const u8 {
        if (!g.component) return "";
        return g.print("{s}boink_step, {s}boink_props, ", .{ if (usesWord(body, "boink_step")) "" else "_", if (usesWord(body, "boink_props")) "" else "_" });
    }

    /// `compHead`, then `boink_cn, ` for an accessor of an each in content for a dynamic slot
    /// or over a slot argument (`ecn`, C4).
    fn accHead(g: *Gen, body: []const u8, ecn: bool) ![]const u8 {
        if (!ecn) return g.compHead(body);
        return g.print("{s}boink_cn, ", .{try g.compHead(body)});
    }

    /// The number of arms of `table` in the module's own tables (not in an await part).
    fn mainArms(table: []const Arm) usize {
        var n: usize = 0;
        for (table) |arm| if (arm.part == null) {
            n += 1;
        };
        return n;
    }

    // ---- resolve ----

    fn innermostEach(g: *Gen) ?u32 {
        const st = g.each_stack.items;
        return if (st.len == 0) null else st[st.len - 1];
    }

    /// The binding of `name` in the first `scope_len` ones, or null: no template name there.
    fn bindingAt(g: *Gen, name: []const u8, scope_len: usize) ?usize {
        var k = scope_len;
        while (k > 0) {
            k -= 1;
            const b = g.scope.items[k];
            if (b.kind == .barrier) return null;
            if (std.mem.eql(u8, b.name, name)) return k;
        }
        return null;
    }

    fn resolveIn(g: *Gen, name: []const u8, scope_len: usize) ?BindKind {
        if (g.bindingAt(name, scope_len)) |k| return g.scope.items[k].kind;
        if (std.mem.eql(u8, name, "model")) return .model;
        if (g.isField(name)) return .{ .field = name };
        if (g.isProp(name)) return .{ .prop = name };
        // DS4: a name of `<script module>`, after a `<script>` name of the same spelling.
        if (inList(g.script_module_names, name) and !inList(g.script_names, name)) return .{ .module_item = name };
        return null;
    }

    fn resolve(g: *Gen, name: []const u8) ?BindKind {
        return g.resolveIn(name, g.scope.items.len);
    }

    fn concatPath(g: *Gen, x: []const []const u8, y: []const []const u8) ![]const []const u8 {
        if (x.len == 0) return y;
        if (y.len == 0) return x;
        const out = try g.a.alloc([]const u8, x.len + y.len);
        @memcpy(out[0..x.len], x);
        @memcpy(out[x.len..], y);
        return out;
    }

    /// The place `name.path` names, through snippet aliases.
    fn placeIn(g: *Gen, name: []const u8, path: []const []const u8, scope_len: usize) !?Place {
        const b = g.resolveIn(name, scope_len) orelse return null;
        return switch (b) {
            .field => |fname| .{ .root = .{ .field = fname }, .path = path },
            .item => |k| .{ .root = .{ .item = k }, .path = path },
            .model => if (path.len == 0) .{ .root = .model, .path = &.{} } else if (g.isField(path[0])) .{ .root = .{ .field = path[0] }, .path = path[1..] } else null,
            .alias => |al| try g.placeIn(al.root, try g.concatPath(al.path, path), al.scope_len),
            .const_ => |c| if (g.payPlaced(c)) .{ .root = .{ .payload = c.pay.? }, .path = path } else null,
            else => null,
        };
    }

    /// A constant that is a writable payload name: its reads and writes have a place (JF5).
    fn payPlaced(g: *const Gen, c: @FieldType(BindKind, "const_")) bool {
        const p = c.pay orelse return false;
        return g.pays.items[p].writable;
    }

    /// The text of the old value at place `p`, by its root name (`overPlace`).
    fn oldOf(g: *Gen, p: Place) ![]const u8 {
        var o: std.ArrayList(u8) = .empty;
        try o.appendSlice(g.a, switch (p.root) {
            .field => |f| f,
            .item => |id| g.eaches.items[id].item_name,
            .payload => |k| g.pays.items[k].name,
            .model, .part, .arg, .iter => unreachable,
        });
        for (p.path) |seg| try o.print(g.a, ".{s}", .{seg});
        return o.items;
    }

    /// The model place under payload roots: `quote` for `words` of `{#match quote}`.
    fn underPay(g: *const Gen, p: Place) Place {
        var q = p;
        while (q.root == .payload) q = g.pays.items[q.root.payload].place.?;
        return q;
    }

    fn place(g: *Gen, name: []const u8, path: []const []const u8) !?Place {
        return g.placeIn(name, path, g.scope.items.len);
    }

    /// The `{#await}` part whose value place `p` is in (AW6.4): its root is the part value, or
    /// an item of an each over one. null: a place of the model.
    fn placePart(g: *const Gen, p: Place) ?u32 {
        return switch (p.root) {
            .part => |k| k,
            .item => |k| g.eachPart(k),
            .payload => |k| g.placePart(g.pays.items[k].place.?),
            .field, .model, .arg, .iter => null,
        };
    }

    /// IT1: the each whose iterated list place `p` is, or is an item of (through the lists of
    /// its items); null: a place of the model, a part value or a slot argument.
    fn placeIter(g: *const Gen, p: Place) ?u32 {
        return switch (p.root) {
            .iter => |k| k,
            .item => |k| g.placeIter(g.eaches.items[k].src),
            .payload => |k| g.placeIter(g.pays.items[k].place.?),
            else => null,
        };
    }

    /// IT1: the items of each `id` are read-only places: it iterates its source, binds a
    /// pattern, or is an inner list in the item of such an each.
    fn eachReadOnly(g: *const Gen, id: u32) bool {
        const info = g.eaches.items[id];
        if (info.iter != null or info.pat != null) return true;
        return switch (info.src.root) {
            .item => |j| g.eachReadOnly(j),
            else => false,
        };
    }

    /// The part whose value each `id` shows (directly, or as the list of an outer item), or null.
    fn eachPart(g: *const Gen, id: u32) ?u32 {
        return g.placePart(g.eaches.items[id].src);
    }

    /// AW6.4: a write to place `p` (`what`: the form) at `pos` is an error when `p` is in a
    /// part value: the list of an each over it is constant in its part.
    fn partWrite(g: *Gen, p: ?Place, pos: u32, what: []const u8) E!void {
        const pl = p orelse return;
        // A slot argument is read-only (C4, JD1 5.2), and so are the items of a list in it.
        if (g.placeArg(pl)) return g.fail(pos, "SLOT", "{s} writes a slot argument or a part of one: slot arguments are read-only. Write a field of this template's model, or let the component write its own state.", .{what});
        if (pl.root == .item and g.eachReadOnly(pl.root.item)) return g.eachWrite(pl.root.item, pos, what, g.eaches.items[pl.root.item].item_name);
        if (g.placePart(pl) == null or pl.root != .item) return;
        const name = g.eaches.items[pl.root.item].item_name;
        return g.fail(pos, "AWAIT EACH", "{s} writes `{s}`, an item of an `{{#each}}` over the value of an `{{#await}}` part: the value is constant in its part (a new value mounts the part again), so its items are read-only. Write a model field (`picked = {s}.id`), or keep the list in the model.", .{ what, name, name });
    }

    /// IT1: `what` (null: the use of a name) at `pos` writes `name`, an item of the read-only each
    /// `id` or a name of its pattern. Only the items of a List field with a plain item name are
    /// places; the message says how to write the container.
    fn eachWrite(g: *Gen, id: u32, pos: u32, what: ?[]const u8, name: []const u8) E {
        // The read-only each that the name is in: an inner list of an item reads the outer one.
        var top = id;
        while (g.eaches.items[top].src.root == .item and g.eaches.items[top].iter == null and g.eaches.items[top].pat == null) top = g.eaches.items[top].src.root.item;
        const t = g.eaches.items[top];
        const tsrc = t.node.src.span.text(g.src);
        const shown = if (std.mem.startsWith(u8, name, "boink_ei")) t.node.item.text(g.src) else name;
        const lead = if (what) |w| try g.print("{s} writes `{s}`, an item of", .{ w, shown }) else try g.print("A write to `{s}`, bound by the pattern of", .{shown});
        if (t.iter == null) return g.fail(pos, "EACH WRITE", "{s} `{{#each {s}}}`: the items of an each with a pattern are read-only, and only the items of a List field with a plain item name are places. Name the item to write its fields: `{{#each {s} as item ({s})}}`.", .{ lead, tsrc, tsrc, g.eachKeyHint(t.node) });
        return g.fail(pos, "EACH WRITE", "{s} `{{#each {s}}}`: its items are read-only, because only the items of a List field are places. {s}", .{ lead, tsrc, try g.iterFix(t) });
    }

    /// How to write the container of an iterated each (`eachWrite`).
    fn iterFix(g: *Gen, t: EachInfo) ![]const u8 {
        const sp = (try g.asPath(g.src, t.node.src.toks)) orelse return "Write the model field that the source reads.";
        // A name of the pattern of an iterated each: its container is written there.
        if (g.resolve(sp.root)) |b| if (b == .const_) if (b.const_.pat) |eid| return g.iterFix(g.eaches.items[eid]);
        const pl = (try g.place(sp.root, sp.path)) orelse return "Write the model field that the source reads.";
        if (pl.root != .field) return "Write the model field that the source reads.";
        const text = t.node.src.span.text(g.src);
        var ty: ?[]const u8 = g.fieldType(pl.root.field);
        for (pl.path) |seg| ty = if (ty) |x| try g.fieldOfType(x, seg) else null;
        if (ty) |x0| {
            var x = x0;
            for (g.aliases) |al| if (std.mem.eql(u8, al.name, x)) {
                x = al.body;
            };
            if (std.mem.startsWith(u8, x, "Dict(")) return g.print("Write the container: `{s} = {s}.insert(key, value)` or `{s} = {s}.remove(key)`.", .{ text, text, text, text });
            if (std.mem.startsWith(u8, x, "Set(")) return g.print("Write the container: `{s} = {s}.insert(item)` or `{s} = {s}.remove(item)`.", .{ text, text, text, text });
        }
        return g.print("Write the field that holds the source, `{s}`.", .{text});
    }

    /// The slot argument that place `p` is, or is an item of a list in (C4); null: none.
    fn argOf(g: *const Gen, p: Place) ?u32 {
        return switch (p.root) {
            .arg => |k| k,
            .item => |k| g.argOf(g.eaches.items[k].src),
            else => null,
        };
    }

    fn placeArg(g: *const Gen, p: Place) bool {
        return g.argOf(p) != null;
    }

    /// The read set of slot argument `k`, in two forms: the bits of a hole (`boundBits`) and
    /// the watch of the eaches around it (`watchBound`). The component makes an argument
    /// from its state and its props, so the read set is the state place of the use and the
    /// paths that its props read (C4c, `UseReads`). Only these two functions state the read
    /// set: a place in an argument comes here too (`placeBits`, `watchRead`).
    fn argBits(g: *Gen, k: u32) E!u64 {
        const use = g.arg_uses.items[g.args.items[k].c];
        var m: u64 = 0;
        for (use.binds) |p| m |= try g.placeBits(p);
        for (use.props) |bs| m |= try g.boundBits(bs);
        return m;
    }

    fn argWatch(g: *Gen, k: u32, pos: u32) E!void {
        const use = g.arg_uses.items[g.args.items[k].c];
        for (use.binds) |p| try g.watchRead(p, pos);
        for (use.props) |bs| try g.watchBound(bs, pos);
    }

    /// The reads of the use `el`, for its content (`analyse`). A bind that is not a
    /// place gives its error after the content, in `analyseComponent`.
    fn useReads(g: *Gen, el: *const parse.Element) E!UseReads {
        var use: UseReads = .{};
        var props: std.ArrayList([]const Bound) = .empty;
        var binds: std.ArrayList(Place) = .empty;
        for (el.attrs) |at| {
            if (at.value != .expr) continue;
            const e = at.value.expr;
            switch (g.attrKind(at)) {
                .bind => if (try g.asPath(g.src, e.toks)) |pp| if (try g.place(pp.root, pp.path)) |pl| try binds.append(g.a, pl),
                .plain => try props.append(g.a, try g.bindings(&.{g.exprCode(e)}, null)),
                else => {},
            }
        }
        use.binds = binds.items;
        use.props = props.items;
        return use;
    }

    /// The read of slot argument `k` in content: a function of the model, the env and the
    /// depth, like a prop (C4).
    fn argRead(g: *Gen, k: u32, mv: []const u8) ![]const u8 {
        g.markCn();
        g.markEnv();
        const x = g.args.items[k];
        return g.print("(boink_cn.a{d}.p{d})({s}, boink_env, boink_d)", .{ x.c, x.pos, mv });
    }

    fn readPlace(g: *Gen, p: Place, mv: []const u8) ![]const u8 {
        var o: std.ArrayList(u8) = .empty;
        switch (p.root) {
            .field => |fname| try o.appendSlice(g.a, try g.fieldGet(mv, fname)),
            .item => |k| try o.appendSlice(g.a, try g.itemCall(k, mv)),
            // `model` is refused in a component (`noteName`).
            .model => try o.appendSlice(g.a, mv),
            .part => |k| try o.print(g.a, "boink_v{d}", .{k}),
            .payload => |k| {
                const pi = &g.pays.items[k];
                pi.used = true;
                try o.print(g.a, "boink_pay_{d}_{d}_{s}({d}, {s})", .{ pi.match, pi.case, pi.name, pi.case, try g.readPlace(pi.place.?, mv) });
            },
            .arg => |k| try o.appendSlice(g.a, try g.argRead(k, mv)),
            // The list of an iterated each is made by its own accessors (`iterList`).
            .iter => unreachable,
        }
        for (p.path) |seg| try o.print(g.a, ".{s}", .{seg});
        return o.items;
    }

    fn uses(g: *Gen, c: Code) ![]lex.Use {
        return lex.freeUses(g.a, c.buf, c.toks);
    }

    fn exprCode(g: *Gen, e: parse.Expr) Code {
        return .{ .buf = g.src, .start = e.span.start, .end = e.span.end, .toks = e.toks, .mapped = true };
    }

    fn synth(g: *Gen, text: []const u8) !Code {
        var ep: u32 = 0;
        const toks = lex.lexAll(g.a, text, 0, text.len, &ep) catch return error.OutOfMemory;
        return .{ .buf = text, .start = 0, .end = @intCast(text.len), .toks = toks, .mapped = false };
    }

    /// A placeholder of a schema pattern (`{value}`, `{attr}`, `{ev}`, `{arg}`) and what it
    /// stands for: a `Code` (copied with its map) or plain text.
    const Piece = struct { key: []const u8, code: ?Code = null, text: []const u8 = "" };

    /// The schema pattern `pat` with each placeholder of `parts` replaced: a `Code` piece is
    /// copied with its map, so `roc check` reports an error in it at its place in the file.
    /// The generated helpers that `pat` names (`boink_str`, `boink_flag`) are emitted.
    fn spliceBuf(g: *Gen, pat: []const u8, parts: []const Piece) !Buf {
        if (std.mem.indexOf(u8, pat, "boink_str(") != null) g.used_str = true;
        if (std.mem.indexOf(u8, pat, "boink_flag(") != null) g.used_flag = true;
        var b: Buf = .{};
        var i: usize = 0;
        var last: usize = 0;
        while (std.mem.indexOfScalarPos(u8, pat, i, '{')) |k| {
            i = k + 1;
            const p = for (parts) |p| {
                if (pat.len - k >= p.key.len + 2 and pat[k + 1 + p.key.len] == '}' and std.mem.eql(u8, pat[k + 1 .. k + 1 + p.key.len], p.key)) break p;
            } else continue;
            try b.s(g.a, pat[last..k]);
            if (p.code) |c| try b.code(g.a, c, c.start, c.end) else try b.s(g.a, p.text);
            i = k + p.key.len + 2;
            last = i;
        }
        try b.s(g.a, pat[last..]);
        return b;
    }

    /// `spliceBuf` as a `Code`: its `runs` map the pieces of the file in it.
    fn spliceCode(g: *Gen, pat: []const u8, parts: []const Piece) !Code {
        const b = try g.spliceBuf(pat, parts);
        var c = try g.synth(b.text.items);
        c.runs = b.runs.items;
        return c;
    }

    fn usePos(c: Code, u: lex.Use, fallback: u32) u32 {
        return if (c.mapped) u.start else fallback;
    }

    // ---- statements ----

    fn codeOf(buf: []const u8, toks: []const lex.Tok, mapped: bool) Code {
        return .{ .buf = buf, .start = toks[0].start, .end = toks[toks.len - 1].end, .toks = toks, .mapped = mapped };
    }

    fn isWord(buf: []const u8, t: lex.Tok, w: []const u8) bool {
        return t.kind == .lower and std.mem.eql(u8, buf[t.start..t.end], w);
    }

    /// `name(.field)*`: the root name and the path, or null.
    fn asPath(g: *Gen, buf: []const u8, toks: []const lex.Tok) !?struct { root: []const u8, path: []const []const u8 } {
        if (toks.len == 0 or toks.len % 2 == 0 or toks[0].kind != .lower or toks[0].effect) return null;
        var path: std.ArrayList([]const u8) = .empty;
        var k: usize = 1;
        while (k < toks.len) : (k += 2) {
            if (toks[k].kind != .dot or toks[k + 1].kind != .lower) return null;
            try path.append(g.a, buf[toks[k + 1].start..toks[k + 1].end]);
        }
        return .{ .root = buf[toks[0].start..toks[0].end], .path = try path.toOwnedSlice(g.a) };
    }

    fn target(g: *Gen, buf: []const u8, toks: []const lex.Tok, mapped: bool, pos: u32) E!Target {
        const p = try g.asPath(buf, toks) orelse
            return g.fail(if (mapped and toks.len > 0) toks[0].start else pos, "STATEMENT", "The left side of `=` must be a path: `todo.done = ...`.", .{});
        return .{ .root = p.root, .path = p.path, .pos = if (mapped) toks[0].start else pos };
    }

    // ---- handler bodies: the classifier (docs/BOINK_HANDLER_BODIES.md 3.2) ----

    fn isOpenTok(k: lex.Kind) bool {
        return k == .lparen or k == .lbrack or k == .lbrace;
    }
    fn isCloseTok(k: lex.Kind) bool {
        return k == .rparen or k == .rbrack or k == .rbrace;
    }

    /// A token that continues the statement above when it starts a line: a binary
    /// operator, `.`, `->`, `|>`, `else`, `and`, `or`, a closer (3.2 "Continued lines").
    fn continues(buf: []const u8, t: lex.Tok) bool {
        return switch (t.kind) {
            .op, .dot, .dotdot, .eq, .fat_arrow, .colon, .comma, .pipe, .rparen, .rbrack, .rbrace => true,
            .lower => isWord(buf, t, "else") or isWord(buf, t, "and") or isWord(buf, t, "or") or isWord(buf, t, "as"),
            else => false,
        };
    }

    /// A token at the end of a line after which the next line continues the statement.
    fn trails(buf: []const u8, t: lex.Tok) bool {
        return switch (t.kind) {
            .op, .dot, .dotdot, .eq, .fat_arrow, .colon, .comma, .pipe, .lparen, .lbrack, .lbrace => true,
            .lower => isWord(buf, t, "else") or isWord(buf, t, "and") or isWord(buf, t, "or") or isWord(buf, t, "if") or isWord(buf, t, "in") or isWord(buf, t, "match"),
            else => false,
        };
    }

    /// A statement starts at `toks[j]` (j > 0) of a statement group: after a `;`, or on a
    /// new line that does not continue the line above.
    fn breaksAt(buf: []const u8, toks: []const lex.Tok, j: usize) bool {
        const t = toks[j];
        return t.semi or (t.nl_before and !continues(buf, t) and !trails(buf, toks[j - 1]));
    }

    /// The end (exclusive) of the statement that starts at `i`.
    fn stmtEnd(buf: []const u8, toks: []const lex.Tok, i: usize) usize {
        var j = i + 1;
        var depth: usize = 0;
        while (j < toks.len) : (j += 1) {
            const t = toks[j];
            if (depth == 0 and (isCloseTok(t.kind) or breaksAt(buf, toks, j))) break;
            if (isOpenTok(t.kind)) depth += 1;
            if (isCloseTok(t.kind) and depth > 0) depth -= 1;
        }
        return j;
    }

    /// The `{` at `i` holds `match` branches: a `=>` at its depth.
    fn isArmGroup(toks: []const lex.Tok, i: usize) bool {
        var depth: usize = 0;
        var j = i + 1;
        while (j < toks.len) : (j += 1) {
            const t = toks[j];
            if (isCloseTok(t.kind)) {
                if (depth == 0) return false;
                depth -= 1;
            } else if (isOpenTok(t.kind)) depth += 1 else if (depth == 0 and t.kind == .fat_arrow) return true;
        }
        return false;
    }

    /// The `{` at `i`, where a statement group may open, is a record: `{ ..r`, `{ a: `,
    /// `{ a, ` (the record rule of TEMPLATES_DESIGN 5.3; `{ a }` is a block here, since a
    /// record is no statement).
    fn stmtRecord(toks: []const lex.Tok, i: usize) bool {
        if (i + 1 >= toks.len) return false;
        const n = toks[i + 1];
        if (n.kind == .dotdot) return true;
        if (n.kind == .lower and i + 2 < toks.len) {
            const k = toks[i + 2].kind;
            return k == .colon or k == .comma;
        }
        return false;
    }

    /// `path =` at `i` with a template root: the root, its path and the `=`.
    fn pathEq(g: *Gen, buf: []const u8, toks: []const lex.Tok, i: usize, end: usize) !?struct { root: []const u8, path: []const []const u8, eq: usize } {
        const t = toks[i];
        if (t.kind != .lower or t.effect) return null;
        const root = buf[t.start..t.end];
        if (lex.isKeyword(root)) return null;
        var path: std.ArrayList([]const u8) = .empty;
        var k = i + 1;
        while (k + 1 < end and toks[k].kind == .dot and toks[k + 1].kind == .lower) : (k += 2) try path.append(g.a, buf[toks[k + 1].start..toks[k + 1].end]);
        if (k >= end or toks[k].kind != .eq) return null;
        return .{ .root = root, .path = path.items, .eq = k };
    }

    const LeafAt = struct { kind: @FieldType(Leaf, "kind"), end: usize, eq: ?usize = null };

    /// The leaf at the statement start `i` (3.1): `path =` with a template root, `drop(x)`,
    /// `select`; null for any other statement (Roc's). A local `name = e` is a write when
    /// `name` is a template name, a Roc local when it is not.
    fn leafAt(g: *Gen, buf: []const u8, toks: []const lex.Tok, i: usize, mapped: bool, pos0: u32) E!?LeafAt {
        const e = stmtEnd(buf, toks, i);
        const t = toks[i];
        const pos = if (mapped) t.start else pos0;
        if (e == i + 1 and isWord(buf, t, "select")) return .{ .kind = .{ .select = pos }, .end = e };
        if (e == i + 4 and isWord(buf, t, "drop") and toks[i + 1].kind == .lparen and toks[i + 2].kind == .lower and toks[i + 3].kind == .rparen)
            return .{ .kind = .{ .drop = .{ .root = buf[toks[i + 2].start..toks[i + 2].end], .path = &.{}, .pos = if (mapped) toks[i + 2].start else pos0 } }, .end = e };
        const pe = try g.pathEq(buf, toks, i, e) orelse return null;
        if (g.resolve(pe.root) == null) {
            if (pe.path.len > 0) return g.fail(pos, "WRITE", "`{s}` is not a model field or an item: a handler writes those.", .{pe.root});
            return null;
        }
        if (pe.eq + 1 >= e) return g.fail(pos, "STATEMENT", "Nothing after `=`.", .{});
        const rhs = codeOf(buf, toks[pe.eq + 1 .. e], mapped);
        if (g.resolve(pe.root).? == .model) {
            if (pe.path.len > 0) return g.fail(pos, "STATEMENT", "Write the field itself: `{s} = ...`.", .{pe.path[0]});
            return .{ .kind = .{ .model = rhs }, .end = e, .eq = pe.eq };
        }
        return .{ .kind = .{ .write = .{ .target = .{ .root = pe.root, .path = pe.path, .pos = pos }, .rhs = rhs } }, .end = e, .eq = pe.eq };
    }

    /// One line of source text, for a message: its white space collapsed, at most 48 bytes.
    fn shortText(g: *Gen, s: []const u8) ![]const u8 {
        const c = try collapse(g.a, s);
        if (c.len <= 48) return c;
        // Not in the middle of a character: Roc rejects the comment.
        var end: usize = 44;
        while (c[end] & 0xC0 == 0x80) end -= 1;
        return g.print("{s} ...", .{c[0..end]});
    }

    /// The tag of an `{#each}` in one line, for a comment (a key can be of more than one).
    fn tagText(g: *Gen, ea: *const parse.Each) ![]const u8 {
        return collapse(g.a, g.src[ea.open..ea.tag_end]);
    }

    /// The body of a handler: the leaves, their runs, the free names, from the tokens (3.2).
    /// It knows no Roc construct: only braces, statement starts and the record rule.
    fn classify(g: *Gen, buf: []const u8, toks0: []const lex.Tok, mapped: bool, start: u32, end: u32) E!Body {
        // A `;` is a statement break: Roc has none (3.1, Q1).
        var toks: std.ArrayList(lex.Tok) = .empty;
        var semi = false;
        for (toks0) |t| {
            if (t.kind == .semicolon) {
                semi = true;
                continue;
            }
            var x = t;
            if (semi) x.semi = true;
            semi = false;
            try toks.append(g.a, x);
        }
        const tk = toks.items;
        if (tk.len == 0) return g.fail(start, "STATEMENT", "This handler has no statement.", .{});
        const Kind = enum { stmt, arm, expr };
        const Grp = struct { kind: Kind, top: bool = false, fresh: bool = true, tail: bool = false, arrow: bool = false, hoist: u32 = 0, run: ?u32 = null };
        var stack: std.ArrayList(Grp) = .empty;
        try stack.append(g.a, .{ .kind = .stmt, .top = true });
        var leaves: std.ArrayList(Leaf) = .empty;
        var runs: std.ArrayList(BodyRun) = .empty;
        const hoist = try g.a.alloc(u32, tk.len);
        var body: Body = .{ .buf = buf, .toks = tk, .mapped = mapped, .start = start, .end = end, .leaves = &.{}, .runs = &.{}, .uses = &.{} };
        var n_arms: u32 = 0;
        var i: usize = 0;
        while (i < tk.len) : (i += 1) {
            const t = tk[i];
            const pos = if (mapped) t.start else start;
            if (t.effect) body.effect = true;
            if (isCloseTok(t.kind)) {
                if (stack.items.len > 1) _ = stack.pop();
                hoist[i] = stack.items[stack.items.len - 1].hoist;
                continue;
            }
            const top = &stack.items[stack.items.len - 1];
            const starts = top.kind != .expr and (top.fresh or top.arrow or breaksAt(buf, tk, i));
            if (starts) {
                const arrow = top.arrow;
                top.fresh = false;
                top.arrow = false;
                top.tail = false;
                if (top.kind == .stmt) top.hoist = @intCast(i);
                if (isWord(buf, t, "return")) return g.fail(pos, "RETURN", "`return` in a handler: the handler ends with the model, so it has no early exit. Write the other branch with `if` ... `else` or `match`.", .{});
                if (try g.leafAt(buf, tk, i, mapped, start)) |lf| {
                    if (top.kind == .arm) {
                        const text = try g.shortText(buf[t.start..tk[lf.end - 1].end]);
                        if (arrow) return g.fail(pos, "MATCH BRANCH", "A `match` branch that writes has its body in braces, since a write is a statement: write `=> {{ {s} }}`.", .{text});
                        return g.fail(pos, "MATCH BRANCH", "`{s}`: a write in a `match` is in the body of a branch, in braces: `pattern => {{ {s} }}`.", .{ text, text });
                    }
                    const run: u32 = top.run orelse blk: {
                        try runs.append(g.a, .{ .first = @intCast(leaves.items.len), .len = 0, .arm = if (top.top) null else n_arms });
                        if (!top.top) n_arms += 1;
                        top.run = @intCast(runs.items.len - 1);
                        break :blk top.run.?;
                    };
                    runs.items[run].len += 1;
                    if (!top.top) body.flat = false;
                    try leaves.append(g.a, .{ .kind = lf.kind, .first = @intCast(i), .end = @intCast(lf.end), .pos = pos, .run = run });
                    const last = lf.eq orelse lf.end - 1;
                    for (i..last + 1) |x| hoist[x] = top.hoist;
                    // The right side is an expression: no leaf in it.
                    top.tail = true;
                    i = last;
                    continue;
                }
                body.flat = false;
            } else if (top.kind == .expr or top.tail) {
                // A write inside an expression or a lambda (3.1).
                const prev = tk[i - 1];
                const lambda_end = prev.kind == .pipe and i >= 2 and lex.endsOperand(tk, buf, i - 1);
                if (t.kind == .lower and (t.nl_before or t.semi or prev.kind == .lbrace or prev.kind == .fat_arrow or lambda_end)) {
                    if (try g.pathEq(buf, tk, i, tk.len)) |pe| if (g.writable(pe.root))
                        return g.fail(pos, "WRITE", "`{s} = ...`: a write must be a statement of the handler, not inside an expression or a lambda (Roc does not reassign a `var` in a lambda either). Use `for x in xs {{ ... }}` for a loop.", .{pe.root});
                }
            }
            hoist[i] = top.hoist;
            switch (t.kind) {
                .lparen, .lbrack => try stack.append(g.a, .{ .kind = .expr, .hoist = top.hoist }),
                .lbrace => {
                    if (top.kind != .expr and !top.tail and !stmtRecord(tk, i)) {
                        // A statement group in this statement ends the run of its group.
                        top.run = null;
                        body.flat = false;
                        const h = top.hoist;
                        try stack.append(g.a, .{ .kind = if (isArmGroup(tk, i)) .arm else .stmt, .hoist = h });
                    } else try stack.append(g.a, .{ .kind = .expr, .hoist = top.hoist });
                },
                .eq => if (top.kind != .expr) {
                    top.tail = true;
                },
                .pipe => if (top.kind != .expr and !lex.endsOperand(tk, buf, i)) {
                    top.tail = true;
                },
                .fat_arrow => if (top.kind == .arm) {
                    top.arrow = true;
                },
                else => {},
            }
        }
        body.leaves = leaves.items;
        body.runs = runs.items;
        body.hoist = hoist;
        // The free names: Roc's binders skipped, the targets of the writes left out (they
        // are not reads, and a write is no Roc binder).
        var masked: std.ArrayList(lex.Tok) = .empty;
        {
            var li: usize = 0;
            var j: usize = 0;
            while (j < tk.len) {
                while (li < leaves.items.len and leaves.items[li].first < j) li += 1;
                if (li < leaves.items.len and leaves.items[li].first == j) {
                    const lf = leaves.items[li];
                    const skip: usize = switch (lf.kind) {
                        .write => |w| 2 + 2 * w.target.path.len,
                        .model => 2,
                        else => 0,
                    };
                    if (skip > 0) {
                        var x = tk[j + skip];
                        x.nl_before = tk[j].nl_before;
                        x.semi = tk[j].semi;
                        try masked.append(g.a, x);
                        j += skip + 1;
                        continue;
                    }
                }
                try masked.append(g.a, tk[j]);
                j += 1;
            }
        }
        var binders: std.ArrayList(lex.Use) = .empty;
        body.uses = lex.freeUsesBinders(g.a, buf, masked.items, &binders) catch return error.OutOfMemory;
        // No Roc binder names a template name (4.4): it would read the binder where the
        // reader expects the template's name, and boink substitutes template names.
        for (binders.items) |b| {
            const pos = if (mapped) b.start else start;
            const what = g.clashWhat(b.name) orelse continue;
            return g.fail(pos, "NAME CLASH", "`{s}` is bound here by Roc (a `match` pattern, a `for` pattern, a lambda parameter or a local) and is {s}: rename it.", .{ b.name, what });
        }
        return body;
    }

    /// `name` is a place a handler writes: a model field, an item, a snippet path, `model`.
    fn writable(g: *Gen, name: []const u8) bool {
        const k = g.resolve(name) orelse return false;
        return switch (k) {
            .field, .item, .model, .alias => true,
            else => false,
        };
    }

    /// What `name` is when a Roc binder in a handler may not have it, or null.
    fn clashWhat(g: *Gen, name: []const u8) ?[]const u8 {
        if (std.mem.eql(u8, name, "_")) return null;
        if (std.mem.startsWith(u8, name, "boink_")) return "a name of the generated code (`boink_`)";
        if (g.isField(name)) return g.print("a field of `{s}` ({f})", .{ g.model, g.diag.loc(g.fieldPos(name)) }) catch "a field of the model";
        if (g.isProp(name)) return "a prop";
        if (g.isReserved(name)) return "a name of the generated code";
        const b = g.resolve(name) orelse return null;
        return switch (b) {
            // A Roc binder binds its own name; boink does not rewrite a bound use (DS4).
            .module_item => null,
            .event => "the parameter of this handler",
            .ctx => "the handler's `Ctx`",
            .item => "an `{#each}` item",
            .index => "an `{#each}` index",
            else => "a name of the template",
        };
    }

    /// The body of a handler attribute (`on...` or `bind:`) on the element `el`.
    fn handlerBody(g: *Gen, at: *const parse.Attr, el: *const parse.Element) E!Body {
        if (g.attrKind(at.*) == .bind) {
            const e = at.value.expr;
            // `p = decode`: in `decode`, `{ev}` is the event text, `{value}` the path (a read of
            // its old value) and `{attr}` the entry's attribute, each mapped (`spliceCode`).
            const u = try g.bindUse(at, el);
            const b = u.b;
            const rhs = try g.spliceCode(if (b.decode.len == 0) "{ev}" else b.decode, &.{
                .{ .key = "ev", .text = bind_event },
                .{ .key = "value", .code = g.exprCode(e) },
                .{ .key = "attr", .code = u.attr },
                .{ .key = "options", .code = u.opts },
            });
            const t = try g.target(g.src, e.toks, true, e.span.start);
            var rb: Buf = .{};
            try rb.code(g.a, rhs, rhs.start, rhs.end);
            // FM3: a bind into a form's draft: after the write, in the same act,
            // `F = F.edit(key)`, and for a choice `.touch(key)` too.
            if (g.opts.schema.form != null) if (try g.formBind(at, el)) |f| {
                const ft: Target = .{ .root = f.root, .path = f.path, .pos = e.span.start };
                return g.leafBody(e.span.start, e.span.end, &.{ t, ft }, &.{ rb, try g.formCall(f, if (f.choice) "edit_touch" else "edit") });
            };
            return g.leafBody(e.span.start, e.span.end, &.{t}, &.{rb});
        }
        const e = at.value.expr;
        return g.classify(g.src, e.toks, true, e.span.start, e.span.end);
    }

    /// A body that boink makes: one write leaf per target, its right side the Roc of `rhs`
    /// (one buffer for all, so the uses of each are in its span).
    fn leafBody(g: *Gen, start: u32, end: u32, targets: []const Target, rhs: []const Buf) E!Body {
        var b: Buf = .{};
        const spans = try g.a.alloc([2]u32, rhs.len);
        for (rhs, 0..) |r, k| {
            if (k > 0) try b.s(g.a, "\n");
            spans[k][0] = @intCast(b.text.items.len);
            try b.buf(g.a, r);
            spans[k][1] = @intCast(b.text.items.len);
        }
        var all = try g.synth(b.text.items);
        all.runs = b.runs.items;
        const leaves = try g.a.alloc(Leaf, rhs.len);
        for (targets, 0..) |t, k| {
            var c = all;
            c.start = spans[k][0];
            c.end = spans[k][1];
            var lo: usize = 0;
            while (lo < all.toks.len and all.toks[lo].start < c.start) lo += 1;
            var hi = lo;
            while (hi < all.toks.len and all.toks[hi].end <= c.end) hi += 1;
            c.toks = all.toks[lo..hi];
            leaves[k] = .{ .kind = .{ .write = .{ .target = t, .rhs = c } }, .pos = start };
        }
        const runs = try g.a.alloc(BodyRun, 1);
        runs[0] = .{ .first = 0, .len = @intCast(rhs.len), .arm = null };
        return .{ .buf = all.buf, .toks = &.{}, .mapped = false, .start = start, .end = end, .leaves = leaves, .runs = runs, .uses = try g.uses(all) };
    }

    // ---- forms (FM3, docs/BOINK_SCHEMA.md 27) ----

    /// `F.edit(key)`, `F.touch(key)`, `F.edit(key).touch(key)` (`edit_touch`) or
    /// `!F.issues(key).is_empty()` (`invalid`) of the form bind `f`.
    fn formCall(g: *Gen, f: FormBind, what: []const u8) !Buf {
        var b: Buf = .{};
        if (std.mem.eql(u8, what, "invalid")) try b.s(g.a, "!");
        try b.s(g.a, f.text);
        const one = if (std.mem.eql(u8, what, "edit_touch")) "edit" else what;
        try b.f(g.a, ".{s}(", .{if (std.mem.eql(u8, one, "invalid")) "issues" else one});
        try b.buf(g.a, f.key);
        try b.s(g.a, ")");
        if (std.mem.eql(u8, what, "edit_touch")) {
            try b.s(g.a, ".touch(");
            try b.buf(g.a, f.key);
            try b.s(g.a, ")");
        }
        if (std.mem.eql(u8, what, "invalid")) try b.s(g.a, ".is_empty()");
        return b;
    }

    /// The form bind of the `bind:` attribute `at` on `el`, or null: its path is not
    /// `F.draft.<rest>` of a field declared `Form(...)` (a model field, an item's field, a
    /// component's bindable prop, through snippet path arguments).
    fn formBind(g: *Gen, at: *const parse.Attr, el: *const parse.Element) E!?FormBind {
        if (g.attrKind(at.*) != .bind or at.value != .expr) return null;
        const e = at.value.expr;
        const p = try g.asPath(g.src, e.toks) orelse return null;
        const pl = try g.place(p.root, p.path) orelse return null;
        var segs: std.ArrayList(FormSeg) = .empty;
        const form = try g.formOf(pl, &segs) orelse return null;
        // The form and each key on the way are read here by their names.
        const root: []const u8 = switch (form.root) {
            .field => |f| f,
            .item => |k| g.eaches.items[k].item_name,
            else => return null,
        };
        const keyed = for (segs.items) |s| {
            if (s == .key) break true;
        } else false;
        const ids: []const u32 = blk: {
            var l: std.ArrayList(u32) = .empty;
            if (form.root == .item) try l.append(g.a, form.root.item);
            for (segs.items) |s| if (s == .key) try l.append(g.a, s.key);
            break :blk l.items;
        };
        for (ids) |k| {
            const name = g.eaches.items[k].item_name;
            const r = g.resolve(name);
            if (r == null or r.? != .item or r.?.item != k)
                return g.fail(e.span.start, "FORM", "`{s}` binds a field of a form through the item `{s}`, which is not in scope here (a snippet sees only its arguments): boink writes the field's key from the item's key. Write the `bind:` in the `{{#each}}` itself, or pass the form's field path as the snippet's argument.", .{ e.span.text(g.src), name });
        }
        var text: std.ArrayList(u8) = .empty;
        try text.appendSlice(g.a, root);
        for (form.path) |s| try text.print(g.a, ".{s}", .{s});
        var key: Buf = .{};
        var pat: std.ArrayList(u8) = .empty;
        for (segs.items, 0..) |s, k| {
            if (k > 0) try pat.append(g.a, '.');
            switch (s) {
                .lit => |l| try pat.appendSlice(g.a, l),
                .key => try pat.append(g.a, '*'),
            }
        }
        if (keyed) {
            try key.s(g.a, "Str.join_with([");
            for (segs.items, 0..) |s, k| {
                if (k > 0) try key.s(g.a, ", ");
                switch (s) {
                    .lit => |l| try key.s(g.a, try g.strLit(l)),
                    .key => |id| try key.buf(g.a, try g.wrapped("boink_str", g.exprCode(g.eaches.items[id].node.key.?))),
                }
            }
            try key.s(g.a, "], \".\")");
        } else try key.s(g.a, try g.strLit(pat.items));
        return .{
            .root = root,
            .path = form.path,
            .text = text.items,
            .key = key,
            .pattern = pat.items,
            .lit = if (keyed) null else pat.items,
            .choice = g.opts.schema.formChoice(el.tag.text(g.src), try g.statics(el)),
        };
    }

    /// The form a place is in (`F` of `F.draft.<rest>`, F's type `Form(...)`), with the key
    /// segments from it to the place appended to `segs`; through the `{#each}` an item is of.
    fn formOf(g: *Gen, pl: Place, segs: *std.ArrayList(FormSeg)) E!?Place {
        const troot: TypeRoot = switch (pl.root) {
            .field => |f| .{ .bind = .{ .field = f } },
            .item => |k| .{ .bind = .{ .item = k } },
            else => return null,
        };
        for (pl.path, 0..) |seg, i| {
            if (!std.mem.eql(u8, seg, "draft")) continue;
            const ty = try g.useType(troot, pl.path[0..i]) orelse continue;
            if (!g.isFormType(ty)) continue;
            for (pl.path[i + 1 ..]) |s| try segs.append(g.a, .{ .lit = s });
            return .{ .root = pl.root, .path = pl.path[0..i] };
        }
        if (pl.root == .item) {
            const k = pl.root.item;
            const outer = try g.formOf(g.eaches.items[k].src, segs) orelse return null;
            try segs.append(g.a, .{ .key = k });
            for (pl.path) |s| try segs.append(g.a, .{ .lit = s });
            return outer;
        }
        return null;
    }

    /// The type text `ty` is core's `Form(i, c)` (`Form(Draft, Code)`, `Form.Form(...)`),
    /// directly or through script aliases.
    fn isFormType(g: *Gen, ty: []const u8) bool {
        var t = std.mem.trim(u8, ty, " \t\r\n");
        var n: u8 = 0;
        while (n < 8) : (n += 1) {
            const al = for (g.aliases) |al| {
                if (std.mem.eql(u8, al.name, t)) break al;
            } else break;
            t = std.mem.trim(u8, al.body, " \t\r\n");
        }
        const open = std.mem.indexOfScalar(u8, t, '(') orelse return false;
        const name = t[0..open];
        const base = if (std.mem.lastIndexOfScalar(u8, name, '.')) |d| name[d + 1 ..] else name;
        return std.mem.eql(u8, base, "Form") and t[t.len - 1] == ')';
    }

    /// `b` as a `Code` (its runs map the pieces of the file in it).
    fn synthBuf(g: *Gen, b: Buf) !Code {
        var c = try g.synth(b.text.items);
        c.runs = b.runs.items;
        return c;
    }

    /// `el` has a plain attribute `name` (static or a hole).
    fn hasAttr(g: *Gen, el: *const parse.Element, name: []const u8) bool {
        for (el.attrs) |x| if (x.form == .plain and std.mem.eql(u8, x.name.text(g.src), name)) return true;
        return false;
    }

    /// FM3: what the form bind `f` (the `bind:` attribute `at` of `el`) adds to the element,
    /// besides the `edit` (and a choice's touch) in its act: the touch on `blur` when the
    /// element has no handler of it (else `lowerAttrs` merges it there), `aria-invalid` and
    /// `name` unless given. The form joins the innermost form container. A `boink explain` row.
    fn formAttrs(g: *Gen, el: *const parse.Element, at: *const parse.Attr, f: FormBind, blur: []const u8, touch: ?Body, out: *std.ArrayList(AttrIR)) E!void {
        const sc = g.opts.schema;
        const w = sc.form.?;
        const pos = at.value.expr.span.start;
        var adds: std.ArrayList(u8) = .empty;
        try adds.print(g.a, "{s} {s}: edit", .{ f.text, try g.strLit(f.pattern) });
        if (f.choice) try adds.appendSlice(g.a, ", touch");
        if (touch) |tb| {
            if (g.mergedOn(el, blur) == null) {
                const h = try g.handler(null, el, blur, null, null, .{ .body = tb, .pos = pos, .what = try g.print("form touch ({s})", .{blur}) });
                try g.oneWriterList(out.items, h, pos);
                try out.append(g.a, .{ .on = h });
            }
            try adds.print(g.a, ", touch on {s}", .{blur});
        }
        if (w.invalid.len > 0 and !g.hasAttr(el, w.invalid)) {
            const c = try g.synthBuf(try g.formCall(f, "invalid"));
            const value = if (sc.typedOf(el.tag.text(g.src), w.invalid)) |t| t.value else "if ({value}) \"true\" else \"false\"";
            const h = try g.textHole(pos, w.invalid, &.{c}, try g.pattern(value, "", c, &.{}));
            try out.append(g.a, .{ .hole = .{ .kind = sc.holes.attr, .name = w.invalid, .idx = h } });
            try adds.print(g.a, ", {s}", .{w.invalid});
        }
        if (w.name.len > 0 and !g.hasAttr(el, w.name)) {
            if (f.lit) |l| {
                try out.append(g.a, .{ .static = .{ .name = w.name, .lit = try g.strLit(l) } });
            } else {
                const h = try g.textHole(pos, w.name, &.{try g.synthBuf(f.key)}, f.key);
                try out.append(g.a, .{ .hole = .{ .kind = sc.holes.attr, .name = w.name, .idx = h } });
            }
            try adds.print(g.a, ", {s}", .{w.name});
        }
        // FM9: the native attributes of the field's rules (`F.hint(key)`), unless given.
        const tag = el.tag.text(g.src);
        const st = try g.statics(el);
        for (w.constraints) |c| {
            if (g.hasAttr(el, c.attr) or !schemam.Schema.constraintOn(c, tag, st)) continue;
            const hb = try g.synthBuf(try g.formCall(f, "hint"));
            const h = try g.textHole(pos, c.attr, &.{hb}, try g.spliceBuf(c.value, &.{.{ .key = "hint", .code = hb }}));
            try out.append(g.a, .{ .hole = .{ .kind = if (c.flag) sc.holes.flag else sc.holes.attr, .name = c.attr, .idx = h } });
            try adds.print(g.a, ", {s}", .{c.attr});
        }
        if (g.form_scopes.items.len > 0) {
            const fs = &g.form_scopes.items[g.form_scopes.items.len - 1];
            for (fs.forms.items) |x| {
                if (std.mem.eql(u8, x.text, f.text)) break;
            } else try fs.forms.append(g.a, f);
        }
        try g.form_keys.append(g.a, .{ .form = f.text, .pattern = f.pattern, .pos = pos });
        const eb = try g.leafBody(pos, pos, &.{.{ .root = f.root, .path = f.path, .pos = pos }}, &.{try g.formCall(f, "edit")});
        try g.ex_forms.append(g.a, .{ .pos = pos, .what = adds.items, .deps = try g.writeSet(eb.leaves) });
    }

    /// FM3 (DUPLICATE, a warning): the handler `at` on the element of the form bind `f` calls
    /// `F.edit(key)` or `F.touch(key)` with the key that boink already gives it.
    fn formDuplicate(g: *Gen, f: FormBind, at: *const parse.Attr, blur: []const u8) E!void {
        const key = f.lit orelse return;
        if (at.value != .expr) return;
        var lits: std.ArrayList(FormLit) = .empty;
        try g.formLits(at.value.expr.toks, &lits);
        const ev = at.arg.text(g.src);
        for (lits.items) |l| {
            if (!std.mem.eql(u8, l.form, f.text) or !std.mem.eql(u8, l.lit, key)) continue;
            if (std.mem.eql(u8, l.method, "edit")) {
                try g.diag.warn(l.pos, "DUPLICATE", "`{s}.edit(\"{s}\")`: boink already calls it in the act of this field's `bind:`, after its write (`boink explain` lists it). Remove it: one way.", .{ f.text, key });
            } else if (std.mem.eql(u8, l.method, "touch") and (f.choice or (blur.len > 0 and std.mem.eql(u8, ev, blur)))) {
                if (f.choice)
                    try g.diag.warn(l.pos, "DUPLICATE", "`{s}.touch(\"{s}\")`: boink already touches this choice in the act of its `bind:` (`boink explain` lists it). Remove it: one way.", .{ f.text, key })
                else
                    try g.diag.warn(l.pos, "DUPLICATE", "`{s}.touch(\"{s}\")`: boink already touches this field on `{s}` (`boink explain` lists it). Remove it: one way.", .{ f.text, key, blur });
            }
        }
    }

    /// A literal form path in a call (FM3): `F.issues("p")`, `F.touch("p")`, `F.edit("p")`,
    /// `Form.issues(F, "p")` (`touch`, `edit` too), and `Form.check_later!(w, io, spec, "p")`
    /// in a `ctx.at(F)` task. `form`: the text of `F` (`signup`, `f.form`).
    const FormLit = struct { form: []const u8, method: []const u8, lit: []const u8, pos: u32 };

    /// The text of the path `toks` (`f.form`), or null when they are no path.
    fn pathText(g: *Gen, toks: []const lex.Tok) !?[]const u8 {
        const p = try g.asPath(g.src, toks) orelse return null;
        var o: std.ArrayList(u8) = .empty;
        try o.appendSlice(g.a, p.root);
        for (p.path) |s| try o.print(g.a, ".{s}", .{s});
        return o.items;
    }

    /// The `FormLit`s of the template tokens `toks`.
    fn formLits(g: *Gen, toks: []const lex.Tok, out: *std.ArrayList(FormLit)) E!void {
        const src = g.src;
        for (toks, 0..) |t, i| {
            if (t.kind != .lower or i < 2 or i + 2 >= toks.len or toks[i - 1].kind != .dot or toks[i + 1].kind != .lparen) continue;
            const m = src[t.start..t.end];
            const close = lex.matching(toks, i + 1) orelse continue;
            const args = toks[i + 2 .. close];
            // The last argument, and the arguments before it.
            var depth: usize = 0;
            var comma: ?usize = null;
            var commas: usize = 0;
            for (args, 0..) |x, k| switch (x.kind) {
                .lparen, .lbrack, .lbrace => depth += 1,
                .rparen, .rbrack, .rbrace => depth -|= 1,
                .comma => if (depth == 0) {
                    comma = k;
                    commas += 1;
                },
                else => {},
            };
            const last = args[if (comma) |c| c + 1 else 0..];
            if (last.len != 1 or last[0].kind != .str) continue;
            const w = src[last[0].start..last[0].end];
            if (w.len < 2 or w[0] != '"' or w[w.len - 1] != '"' or std.mem.indexOfScalar(u8, w, '\\') != null) continue;
            const lit = w[1 .. w.len - 1];
            const qualified = toks[i - 2].kind == .upper and std.mem.eql(u8, src[toks[i - 2].start..toks[i - 2].end], "Form");
            if (t.effect and std.mem.eql(u8, m, "check_later!") and qualified and commas == 3) {
                // The form of the task: the nearest `ctx.at(F)` before the call.
                var j = i;
                const form: ?[]const u8 = while (j > 1) {
                    j -= 1;
                    if (toks[j].kind == .lparen and toks[j - 1].kind == .lower and std.mem.eql(u8, src[toks[j - 1].start..toks[j - 1].end], "at") and j >= 2 and toks[j - 2].kind == .dot) {
                        const c2 = lex.matching(toks, j) orelse break null;
                        break try g.pathText(toks[j + 1 .. c2]);
                    }
                } else null;
                if (form) |fm| try out.append(g.a, .{ .form = fm, .method = "check_later!", .lit = lit, .pos = last[0].start });
                continue;
            }
            if (t.effect) continue;
            const known = std.mem.eql(u8, m, "issues") or std.mem.eql(u8, m, "hint") or std.mem.eql(u8, m, "touch") or std.mem.eql(u8, m, "edit");
            if (!known) continue;
            if (qualified) {
                if (commas != 1) continue;
                const form = try g.pathText(args[0..comma.?]) orelse continue;
                try out.append(g.a, .{ .form = form, .method = m, .lit = lit, .pos = last[0].start });
            } else {
                if (commas != 0) continue;
                // The receiver: the path that ends before the dot.
                var s = i - 1;
                while (s >= 2 and toks[s - 1].kind == .lower and toks[s - 2].kind == .dot) s -= 2;
                if (s >= 1 and toks[s - 1].kind == .lower) s -= 1 else continue;
                if (s > 0 and toks[s - 1].kind == .dot) continue;
                const form = try g.pathText(toks[s .. i - 1]) orelse continue;
                try out.append(g.a, .{ .form = form, .method = m, .lit = lit, .pos = last[0].start });
            }
        }
    }

    /// The tokens of every expression of the template `nodes`, appended to `out`.
    fn formExprs(g: *Gen, nodes: []const parse.Node, out: *std.ArrayList([]const lex.Tok)) !void {
        for (nodes) |n| switch (n) {
            .element => |el| {
                for (el.attrs) |at| switch (at.value) {
                    .expr => |e| try out.append(g.a, e.toks),
                    .mixed => |parts| for (parts) |p| if (p == .expr) try out.append(g.a, p.expr.toks),
                    else => {},
                };
                try g.formExprs(el.kids, out);
            },
            .text => {},
            .expr => |e| try out.append(g.a, e.toks),
            .if_ => |x| {
                for (x.arms) |arm| {
                    try out.append(g.a, arm.cond.toks);
                    try g.formExprs(arm.body, out);
                }
                if (x.else_) |b| try g.formExprs(b, out);
            },
            .each => |x| {
                try out.append(g.a, x.src.toks);
                if (x.key) |k| try out.append(g.a, k.toks);
                try g.formExprs(x.body, out);
                if (x.else_) |b| try g.formExprs(b, out);
            },
            .key => |x| {
                try out.append(g.a, x.e.toks);
                try g.formExprs(x.body, out);
            },
            .const_ => |x| try out.append(g.a, x.e.toks),
            .snippet => |x| try g.formExprs(x.body, out),
            .render => |x| {
                try out.append(g.a, x.e.toks);
                if (x.fallback) |b| try g.formExprs(b, out);
            },
            .await_ => |x| {
                try out.append(g.a, x.task.toks);
                try g.formExprs(x.pending, out);
                if (x.then_) |p| try g.formExprs(p.body, out);
                if (x.catch_) |p| try g.formExprs(p.body, out);
            },
            .match_ => |x| {
                try out.append(g.a, x.e.toks);
                for (x.cases) |cs| {
                    if (cs.guard) |gd| try out.append(g.a, gd.toks);
                    try g.formExprs(cs.body, out);
                }
            },
        };
    }

    /// The literal path `lit` is a key of the pattern `pat` (`*` for an each key), or a
    /// group above one; `""` is the whole form.
    fn formPathFits(lit: []const u8, pat: []const u8) bool {
        if (lit.len == 0) return true;
        var li = std.mem.splitScalar(u8, lit, '.');
        var pi = std.mem.splitScalar(u8, pat, '.');
        while (li.next()) |l| {
            const p = pi.next() orelse return false;
            if (!std.mem.eql(u8, p, "*") and !std.mem.eql(u8, p, l)) return false;
        }
        return true;
    }

    /// FM3's checks over the whole template: FORM PATH (an error: a literal path that no bind
    /// of its form covers) and FORM STATE (a warning: nothing reads `F.state` of a form with binds).
    fn formChecks(g: *Gen, nodes: []const parse.Node) E!void {
        if (g.form_keys.items.len == 0) return;
        var exprs: std.ArrayList([]const lex.Tok) = .empty;
        try g.formExprs(nodes, &exprs);
        var lits: std.ArrayList(FormLit) = .empty;
        for (exprs.items) |t| try g.formLits(t, &lits);
        for (lits.items) |l| {
            var any = false;
            var fits = false;
            var keys: std.ArrayList([]const u8) = .empty;
            for (g.form_keys.items) |k| if (std.mem.eql(u8, k.form, l.form)) {
                any = true;
                if (formPathFits(l.lit, k.pattern)) fits = true;
                if (!inList(keys.items, k.pattern)) try keys.append(g.a, k.pattern);
            };
            if (!any or fits) continue;
            const what = if (std.mem.eql(u8, l.method, "check_later!")) try g.print("Form.check_later!(..., \"{s}\")", .{l.lit}) else try g.print("{s}.{s}(\"{s}\")", .{ l.form, l.method, l.lit });
            const hint = try didYouMean(g.a, keys.items, l.lit, "", "");
            return g.fail(l.pos, "FORM PATH", "`{s}`: no `bind:` of the form `{s}` has the key `{s}` or a key under it, so this reaches no field (a message there never shows). Its keys are {s} (`*`: the key of an `{{#each}}` item).{s}", .{ what, l.form, l.lit, try schemam.listText(g.a, keys.items, "", ""), hint });
        }
        var done: std.ArrayList([]const u8) = .empty;
        for (g.form_keys.items) |k| {
            if (inList(done.items, k.form)) continue;
            try done.append(g.a, k.form);
            const reads = for (exprs.items) |t| {
                if (try g.readsField(t, k.form, "state")) break true;
            } else false;
            if (!reads) try g.diag.warn(k.pos, "FORM STATE", "Nothing in the template reads `{s}.state`, so a submit that fails (`Failed(p)`, a network error or a status other than 422) shows nothing. Show it, for example `{{#match {s}.state}}{{:case Failed(p)}}<p role=\"alert\">{{Http.message(HttpErr(p))}}</p>{{:case _}}{{/match}}`.", .{ k.form, k.form });
        }
    }

    /// The tokens `toks` read `<form>.<field>` (`signup.state`).
    fn readsField(g: *Gen, toks: []const lex.Tok, form: []const u8, field: []const u8) !bool {
        for (toks, 0..) |t, i| {
            if (t.kind != .lower or i < 2 or toks[i - 1].kind != .dot or !std.mem.eql(u8, g.src[t.start..t.end], field)) continue;
            var s = i - 1;
            while (s >= 2 and toks[s - 1].kind == .lower and toks[s - 2].kind == .dot) s -= 2;
            if (s >= 1 and toks[s - 1].kind == .lower) s -= 1 else continue;
            const p = try g.pathText(toks[s .. i - 1]) orelse continue;
            if (std.mem.endsWith(u8, p, form) and (p.len == form.len or p[p.len - form.len - 1] == '.')) return true;
        }
        return false;
    }

    /// FM3: a button with no `type` (BUTTON TYPE) or a `type="reset"` element (RESET) in the
    /// innermost form container: recorded, an error when the container has form binds.
    fn formButton(g: *Gen, el: *const parse.Element) !void {
        const w = g.opts.schema.form orelse return;
        if (w.button.len == 0 or g.form_scopes.items.len == 0) return;
        const fs = &g.form_scopes.items[g.form_scopes.items.len - 1];
        const tag = el.tag.text(g.src);
        var ty: ?parse.Value = null;
        for (el.attrs) |x| if (x.form == .plain and std.mem.eql(u8, x.name.text(g.src), "type")) {
            ty = x.value;
        };
        const reset = if (ty) |v| v == .text and std.mem.eql(u8, v.text.text(g.src), "reset") else false;
        if (reset and (std.mem.eql(u8, tag, w.button) or std.mem.eql(u8, tag, "input"))) try fs.resets.append(g.a, el.open);
        if (ty == null and std.mem.eql(u8, tag, w.button)) try fs.untyped.append(g.a, el.open);
    }

    /// FM3: the end of a form container with form binds: BUTTON TYPE and RESET, then its
    /// `novalidate` (unless given) and one focus effect per form (`boink explain` rows).
    fn formContainer(g: *Gen, el: *const parse.Element, attrs: []const AttrIR, kids: []VNode, fs: FormScope) E!struct { attrs: []const AttrIR, kids: []VNode } {
        const w = g.opts.schema.form.?;
        const f0 = fs.forms.items[0];
        if (fs.untyped.items.len > 0) return g.fail(fs.untyped.items[0], "BUTTON TYPE", "A `<{s}>` with no `type` in a `<{s}>` with the fields of `{s}`: a button with no type submits its form, so this one would submit it too (\"Add a row\" sends the form). Write `type=\"button\"` for a button with its own `onclick`, or `type=\"submit\"` for the one that submits.", .{ w.button, w.container, f0.text });
        if (fs.resets.items.len > 0) return g.fail(fs.resets.items[0], "RESET", "`type=\"reset\"` in a `<{s}>` with the fields of `{s}`: the browser resets the fields without input events, so the model and the screen would differ. Write `type=\"button\" onclick={{|_| {s} = Form.new({s}.initial)}}`.", .{ w.container, f0.text, f0.text, f0.text });
        var a2: std.ArrayList(AttrIR) = .empty;
        try a2.appendSlice(g.a, attrs);
        var k2: std.ArrayList(VNode) = .empty;
        try k2.appendSlice(g.a, kids);
        var adds: std.ArrayList(u8) = .empty;
        var deps: u64 = 0;
        if (w.novalidate.len > 0 and !g.hasAttr(el, w.novalidate)) {
            try a2.append(g.a, .{ .static = .{ .name = w.novalidate, .lit = "\"\"" } });
            try adds.appendSlice(g.a, w.novalidate);
        }
        if (w.focus.len > 0) for (fs.forms.items) |f| {
            // The form is read by its name here: an item's form whose container is outside
            // the item has no effect (the item's fields still focus with `ctx.focus!`).
            const r = g.resolve(f.root) orelse continue;
            if (r != .field and r != .item) continue;
            try k2.append(g.a, try g.formEffect(el, f));
            try adds.print(g.a, "{s}the focus effect of {s}", .{ if (adds.items.len > 0) ", " else "", f.text });
            if (w.orphans and r == .field and !g.component) {
                try k2.append(g.a, .{ .note = .{ .text = f.text, .root = f.root, .path = f.path } });
                try g.addImport("import core.Form");
                g.used_orphans = true;
            }
            const eb = try g.leafBody(el.open, el.open, &.{.{ .root = f.root, .path = f.path, .pos = el.open }}, &.{try g.formCall(f, "edit")});
            deps |= try g.writeSet(eb.leaves);
        };
        if (adds.items.len > 0) try g.ex_forms.append(g.a, .{ .pos = el.open, .what = adds.items, .deps = deps, .verb = "reads" });
        return .{ .attrs = a2.items, .kids = k2.items };
    }

    /// FM3: the focus effect of the form `f` in its container `el`: a task node keyed on
    /// `F.focus`, whose handler focuses the first invalid field when it changes (not at the
    /// start, `focus` 0): `<boink:effect key={F.focus} on={|_, ctx| if (F.focus > 0) ctx.focus!(sel) else {}} />`.
    fn formEffect(g: *Gen, el: *const parse.Element, f: FormBind) E!VNode {
        const sc = g.opts.schema;
        const w = sc.form.?;
        const sub = sc.sub("effect").?;
        const pos = el.open;
        const text = try g.print("if ({s}.focus > 0) {s}.focus!({s}) else {{}}", .{ f.text, syn_ctx, try g.strLit(w.focus) });
        const code = try g.synth(text);
        const body = try g.classify(code.buf, code.toks, false, 0, code.end);
        const h = try g.handler(null, el, sub.kind, sub.value, null, .{ .body = body, .pos = pos, .what = try g.print("form focus ({s}.focus)", .{f.text}), .ctx = true });
        const kc = try g.synth(try g.print("{s}.focus", .{f.text}));
        const kh = try g.textHole(pos, "<form> focus key", &.{kc}, try g.wrapped("boink_str", kc));
        return .{ .sub = .{ .kind = sub.kind, .arg = try g.strLit(if (h.writers.len > 0) h.writers else ""), .on = h, .key = kh } };
    }

    /// `el` is `<boink:persist>` or `<boink:query>` (its schema subscription has `persist` or
    /// `query`): its `bind:value` is a model path, not a bind entry of an input.
    fn isPathBind(g: *Gen, el: *const parse.Element) bool {
        const tag = el.tag.text(g.src);
        if (!std.mem.startsWith(u8, tag, "boink:")) return false;
        const sub = g.opts.schema.sub(tag["boink:".len..]) orelse return false;
        return sub.persist or sub.query;
    }

    fn checkHandlerValue(g: *Gen, at: *const parse.Attr, el: *const parse.Element) E!void {
        const bind = g.attrKind(at.*) == .bind;
        if (at.value != .expr) return g.fail(at.name.start, "HANDLER", "`{s}` needs statements in braces: `{s}={{{s}...}}`.", .{ at.name.text(g.src), at.name.text(g.src), if (bind) "" else "|_| " });
        if (!bind and at.param == null) return g.noParam(at);
        if (bind) _ = try g.bindUse(at, el);
    }

    /// A `bind:` attribute on its element: the schema entry, and the code of the entry's
    /// `attr` (`{attr}`): a `Str` literal of its static text, or its hole (`hole`).
    const BindUse = struct {
        b: *const schemam.Bind,
        attr: ?Code = null,
        hole: bool = false,
        /// FM10: the list of the option values (`{options}`) of an entry with `options`.
        opts: ?Code = null,
    };

    /// FM10: the typed select whose options are lowered: its entry, the list of its option
    /// values, and the bound path.
    const OptCtx = struct { b: *const schemam.Bind, opts: Code, path: Code };

    /// The plain attributes of `el` with static text, decoded: what a `when` matches.
    fn statics(g: *Gen, el: *const parse.Element) ![]const schemam.Match {
        var out: std.ArrayList(schemam.Match) = .empty;
        for (el.attrs) |x| if (x.form == .plain) switch (x.value) {
            .text => |t| try out.append(g.a, .{ .attr = x.name.text(g.src), .text = try decode(g.a, t.text(g.src)) }),
            .none => try out.append(g.a, .{ .attr = x.name.text(g.src) }),
            else => {},
        };
        return out.items;
    }

    /// The entry of the `bind:` attribute `at` on `el` (docs/BOINK_SCHEMA.md 16), by the tag
    /// and the static attributes. Errors (title `BIND`, at the name): no entry, a `refuse`
    /// entry, and the entry's `attr` missing or text with holes. The names of a hole `attr`
    /// are checked here, in the scope of the element: the handler, which also reads them,
    /// binds its own parameters.
    fn bindUse(g: *Gen, at: *const parse.Attr, el: *const parse.Element) E!BindUse {
        const tag = el.tag.text(g.src);
        const title = try upper(g.a, at.prefix);
        const what = try g.print("{s}:{s}", .{ at.prefix, at.arg.text(g.src) });
        const st = try g.statics(el);
        const ty = try g.bindType(at);
        const b = g.opts.schema.bindOfType(tag, at.arg.text(g.src), st, if (ty) |t| t.kind else null) orelse return g.noBind(at, tag, st);
        if (b.refuse.len > 0) {
            if (b.types.len == 0) return g.fail(at.name.start, title, "{s}", .{b.refuse});
            return g.fail(at.value.expr.span.start, "BIND TYPE", "{s}", .{try std.mem.replaceOwned(u8, g.a, b.refuse, "{type}", ty.?.text)});
        }
        if (b.import.len > 0) try g.addImport(b.import);
        var u: BindUse = .{ .b = b };
        if (b.options.len > 0) u.opts = try g.optionList(el, b);
        // FM11: the titles are an attribute of the element (macOS `choices={[...]}`).
        if (b.options_attr.len > 0) {
            for (el.attrs) |*x| {
                if (x.form != .plain or !std.mem.eql(u8, x.name.text(g.src), b.options_attr)) continue;
                const e = switch (x.value) {
                    .expr => |e| e,
                    else => break,
                };
                try g.checkBoinkNames(g.src, e.toks);
                const c = g.exprCode(e);
                for (try g.uses(c)) |us| try g.checkUnbound(us.name, us.start, c.buf, c.toks, false);
                u.opts = c;
                break;
            }
            if (u.opts == null) return g.fail(at.name.start, "BIND TYPE", "`{s}` of a typed field needs `{s}={{...}}` on this `<{s}>`: the list of titles, with a `values={{...}}` list of the field's values of the same length.", .{ what, b.options_attr, tag });
        }
        if (b.peers) u.opts = try g.peerList(at, el);
        if (b.attr.len == 0) return u;
        for (el.attrs) |*x| {
            if (x.form != .plain or !std.mem.eql(u8, x.name.text(g.src), b.attr)) continue;
            switch (x.value) {
                .text => |t| {
                    u.attr = try g.literal(t);
                    return u;
                },
                .expr => |e| {
                    try g.checkBoinkNames(g.src, e.toks);
                    const c = g.exprCode(e);
                    for (try g.uses(c)) |us| try g.checkUnbound(us.name, us.start, c.buf, c.toks, false);
                    u.attr = c;
                    u.hole = true;
                    return u;
                },
                .mixed => return g.fail(at.name.start, title, "`{s}`: `{s}` is static text or one hole, not text with holes.", .{ what, b.attr }),
                .none => break,
            }
        }
        return g.fail(at.name.start, title, "`{s}` needs `{s}` on this `<{s}>`: static text (`{s}=\"s\"`) or one hole (`{s}={{x}}`).", .{ what, b.attr, try g.whenText(tag, b.when), b.attr, b.attr });
    }

    /// FM10: the entry of the `bind:` attribute `at` on `el`, by its field's type.
    fn bindEntry(g: *Gen, at: *const parse.Attr, el: *const parse.Element) E!?*const schemam.Bind {
        const ty = try g.bindType(at);
        return g.opts.schema.bindOfType(el.tag.text(g.src), at.arg.text(g.src), try g.statics(el), if (ty) |t| t.kind else null);
    }

    const BindTy = struct { kind: schemam.Bind.Ty, text: []const u8 };

    /// FM10: the declared type of the path a `bind:` names (the script's Model and aliases,
    /// an `{#each}` item's type), and its kind; null when boink cannot read it.
    fn bindType(g: *Gen, at: *const parse.Attr) E!?BindTy {
        if (at.value != .expr) return null;
        const e = at.value.expr;
        const p = try g.asPath(g.src, e.toks) orelse return null;
        const pl = try g.place(p.root, p.path) orelse return null;
        var ty: []const u8 = undefined;
        var rest = pl.path;
        switch (pl.root) {
            .field => |f| ty = g.fieldType(f) orelse return null,
            .item => |k| ty = g.eaches.items[k].item_type orelse return null,
            .model => {
                if (rest.len == 0) return null;
                ty = g.fieldType(rest[0]) orelse return null;
                rest = rest[1..];
            },
            else => return null,
        }
        for (rest) |seg| ty = try g.fieldIn(ty, seg) orelse return null;
        const text = std.mem.trim(u8, ty, " \t\r\n");
        return .{ .kind = g.tyKind(text) orelse return null, .text = text };
    }

    /// The type of the field `seg` of the type text `ty`: through the script's aliases, a
    /// nominal record of the script (`Draft := { ... }.{`), and a `Form(i, c)`'s `draft` (`i`).
    fn fieldIn(g: *Gen, ty: []const u8, seg: []const u8) !?[]const u8 {
        var t = std.mem.trim(u8, ty, " \t\r\n");
        var n: u8 = 0;
        while (n < 8) : (n += 1) {
            const al = for (g.aliases) |al| {
                if (std.mem.eql(u8, al.name, t)) break al;
            } else break;
            t = std.mem.trim(u8, al.body, " \t\r\n");
        }
        if (std.mem.eql(u8, seg, "draft") and g.isFormType(t)) {
            const open = std.mem.indexOfScalar(u8, t, '(').?;
            const inner = t[open + 1 .. t.len - 1];
            var depth: usize = 0;
            for (inner, 0..) |c, i| switch (c) {
                '(', '[', '{' => depth += 1,
                ')', ']', '}' => depth -|= 1,
                ',' => if (depth == 0) return std.mem.trim(u8, inner[0..i], " \t\r\n"),
                else => {},
            };
            return null;
        }
        if (try g.fieldOfType(t, seg)) |f| return f;
        const body = g.nominalRecord(t) orelse return null;
        const fs = (try parse.recordFields(g.a, body)) orelse return null;
        for (fs) |fl| if (std.mem.eql(u8, fl.name, seg)) return fl.ty;
        return null;
    }

    /// The record of a nominal type of the script, `Name := { ... }` (with or without a
    /// method block after it), or null.
    fn nominalRecord(g: *Gen, name: []const u8) ?[]const u8 {
        if (name.len == 0 or !std.ascii.isUpper(name[0])) return null;
        var p: usize = 0;
        while (std.mem.indexOfPos(u8, g.src, p, name)) |k| {
            p = k + name.len;
            if (k > 0 and g.src[k - 1] != '\n') continue;
            const rest = std.mem.trimStart(u8, g.src[k + name.len ..], " ");
            if (!std.mem.startsWith(u8, rest, ":=") and !std.mem.startsWith(u8, rest, "::")) continue;
            const r = std.mem.trimStart(u8, rest[2..], " ");
            if (r.len == 0 or r[0] != '{') return null;
            var depth: usize = 0;
            for (r, 0..) |c, i| switch (c) {
                '{', '(', '[' => depth += 1,
                '}', ')', ']' => {
                    depth -= 1;
                    if (depth == 0) return r[0 .. i + 1];
                },
                else => {},
            };
            return null;
        }
        return null;
    }

    /// The kind of the type text `ty` (FM10), through the script's aliases; null for a type
    /// variable or text boink does not read.
    fn tyKind(g: *Gen, ty: []const u8) ?schemam.Bind.Ty {
        var t = std.mem.trim(u8, ty, " \t\r\n");
        var n: u8 = 0;
        while (n < 8) : (n += 1) {
            const al = for (g.aliases) |al| {
                if (std.mem.eql(u8, al.name, t)) break al;
            } else break;
            t = std.mem.trim(u8, al.body, " \t\r\n");
        }
        if (t.len == 0 or !(std.ascii.isUpper(t[0]) or t[0] == '[' or t[0] == '{' or t[0] == '(')) return null;
        const open = std.mem.indexOfScalar(u8, t, '(') orelse t.len;
        const name = t[0..open];
        const base = if (std.mem.lastIndexOfScalar(u8, name, '.')) |d| name[d + 1 ..] else name;
        const eq = std.mem.eql;
        if (eq(u8, t, "Str")) return .str;
        if (eq(u8, t, "Bool") or eq(u8, t, "Bool.Bool")) return .bool;
        if (open == t.len and inList(&number_types, base)) return .number;
        if (eq(u8, base, "Entry") and open < t.len) return .entry;
        if (eq(u8, base, "List") and open < t.len) return .list;
        if (eq(u8, base, "Try") and open < t.len) {
            // `Try(t, [Empty, Bad(Str)])` is `Bind.Entry(t)`.
            var tight: std.ArrayList(u8) = .empty;
            for (t) |c| if (c != ' ' and c != '\t' and c != '\n' and c != '\r') tight.append(g.a, c) catch return .value;
            if (std.mem.endsWith(u8, tight.items, ",[Empty,Bad(Str)])") or std.mem.endsWith(u8, tight.items, ",[Bad(Str),Empty])")) return .entry;
        }
        return .value;
    }

    const number_types = [_][]const u8{ "U8", "U16", "U32", "U64", "U128", "I8", "I16", "I32", "I64", "I128", "F32", "F64", "Dec" };

    /// FM10: the values of the `b.options` elements of `el` in template order, as one Roc list
    /// expression: `[a]`, `List.join([[a], xs.join_map(|boink_o0| [boink_o0.id])])`. Through
    /// elements around them (`optgroup`) and `{#each}` blocks, whose item becomes the lambda's
    /// parameter. An option needs a `value`; another kind of block is refused (BIND TYPE).
    fn optionList(g: *Gen, el: *const parse.Element, b: *const schemam.Bind) E!Code {
        var parts: std.ArrayList(OptPart) = .empty;
        try g.optionParts(el.kids, b, &.{}, &parts);
        return g.synthBuf(try g.listJoin(parts.items));
    }

    /// A part of an option list: one value (`item`), or a list (an `{#each}`'s).
    const OptPart = struct { b: Buf, item: bool };

    /// The list of `parts`: the values next to each other in one list literal, the lists
    /// joined: `[a, b]`, `List.join([[a], xs.join_map(...)])`.
    fn listJoin(g: *Gen, parts: []const OptPart) !Buf {
        var lists: std.ArrayList(Buf) = .empty;
        var k: usize = 0;
        while (k < parts.len) {
            var l: Buf = .{};
            if (!parts[k].item) {
                try l.buf(g.a, parts[k].b);
                k += 1;
            } else {
                try l.s(g.a, "[");
                var first = true;
                while (k < parts.len and parts[k].item) : (k += 1) {
                    if (!first) try l.s(g.a, ", ");
                    first = false;
                    try l.buf(g.a, parts[k].b);
                }
                try l.s(g.a, "]");
            }
            try lists.append(g.a, l);
        }
        var out: Buf = .{};
        if (lists.items.len == 0) {
            try out.s(g.a, "[]");
        } else if (lists.items.len == 1) {
            try out.buf(g.a, lists.items[0]);
        } else {
            try out.s(g.a, "List.join([");
            for (lists.items, 0..) |p, i| {
                if (i > 0) try out.s(g.a, ", ");
                try out.buf(g.a, p);
            }
            try out.s(g.a, "])");
        }
        return out;
    }

    const OptSub = struct { name: []const u8, to: []const u8 };

    fn optionParts(g: *Gen, nodes: []const parse.Node, b: *const schemam.Bind, subs: []const OptSub, parts: *std.ArrayList(OptPart)) E!void {
        for (nodes) |*n| switch (n.*) {
            .text => {},
            .element => |*x| {
                if (!std.mem.eql(u8, x.tag.text(g.src), b.options)) {
                    try g.optionParts(x.kids, b, subs, parts);
                    continue;
                }
                const v = for (x.attrs) |*a| {
                    if (a.form == .plain and std.mem.eql(u8, a.name.text(g.src), "value")) break a;
                } else return g.fail(x.open, "BIND TYPE", "This `<{s}>` of a typed `bind:` has no `value`: boink keys each option by its place and gives the field the option's `value={{...}}`. Write `value={{...}}`, a Roc value of the field's type.", .{b.options});
                var p: Buf = .{};
                switch (v.value) {
                    .text => |t| try p.s(g.a, try g.strLit(try decode(g.a, t.text(g.src)))),
                    .expr => |e| try g.substCopy(&p, g.exprCode(e), subs),
                    else => return g.fail(v.name.start, "BIND TYPE", "The `value` of an `<{s}>` of a typed `bind:` is static text or one hole, not text with holes.", .{b.options}),
                }
                try parts.append(g.a, .{ .b = p, .item = true });
            },
            .each => |*x| {
                if (x.index != null) return g.fail(x.open, "BIND TYPE", "The options of a typed `bind:` are in an `{{#each}}` with an index: an option's DOM value is its place among all the options, not the index. Remove the index.", .{});
                var inner: std.ArrayList(OptPart) = .empty;
                const name = try g.print("boink_o{d}", .{subs.len});
                const more = try g.a.alloc(OptSub, subs.len + 1);
                @memcpy(more[0..subs.len], subs);
                more[subs.len] = .{ .name = x.item.text(g.src), .to = name };
                try g.optionParts(x.body, b, more, &inner);
                if (inner.items.len == 0) continue;
                var p: Buf = .{};
                try g.substCopy(&p, g.exprCode(x.src), subs);
                try p.f(g.a, ".join_map(|{s}| ", .{name});
                try p.buf(g.a, try g.listJoin(inner.items));
                try p.s(g.a, ")");
                try parts.append(g.a, .{ .b = p, .item = false });
            },
            .const_ => {},
            .expr => |e| try g.optionBlock(e.span.start, b),
            .if_ => |x| try g.optionBlock(x.open, b),
            .key => |x| try g.optionBlock(x.open, b),
            .snippet => |x| try g.optionBlock(x.open, b),
            .render => |x| try g.optionBlock(x.open, b),
            .await_ => |x| try g.optionBlock(x.open, b),
            .match_ => |x| try g.optionBlock(x.open, b),
        };
    }

    /// FM14: the `value`s of the peers of the `bind:` `at` on `el` (the elements with the same
    /// bind of the same path and `type`) in document order, as one Roc list expression (see
    /// `optionList`): a checkbox group's options. The scope is the template, or the body of
    /// the `{#each}` whose item the path starts with (each item has its own group). A checkbox
    /// that the walk does not reach (in a `{#match}` or a snippet) is added at the end.
    fn peerList(g: *Gen, at: *const parse.Attr, el: *const parse.Element) E!Code {
        const path = std.mem.trim(u8, g.src[at.value.expr.span.start..at.value.expr.span.end], " \t\r\n");
        var n: usize = 0;
        while (n < path.len and (std.ascii.isAlphanumeric(path[n]) or path[n] == '_')) n += 1;
        var scope: []const parse.Node = g.tree;
        var k = g.each_stack.items.len;
        while (k > 0) {
            k -= 1;
            const ea = g.eaches.items[g.each_stack.items[k]];
            if (std.mem.eql(u8, ea.item_name, path[0..n])) {
                scope = ea.node.body;
                break;
            }
        }
        var parts: std.ArrayList(OptPart) = .empty;
        var found = false;
        try g.peerParts(scope, at, el, path, &.{}, &parts, &found);
        if (!found) try parts.append(g.a, .{ .b = try g.peerValue(el, &.{}), .item = true });
        return g.synthBuf(try g.listJoin(parts.items));
    }

    /// The `value` of the peer `x`, its each items replaced by `subs`.
    fn peerValue(g: *Gen, x: *const parse.Element, subs: []const OptSub) E!Buf {
        var p: Buf = .{};
        for (x.attrs) |*a| if (a.form == .plain and std.mem.eql(u8, a.name.text(g.src), "value")) switch (a.value) {
            .text => |t| try p.s(g.a, try g.strLit(try decode(g.a, t.text(g.src)))),
            .expr => |e| try g.substCopy(&p, g.exprCode(e), subs),
            else => {},
        };
        return p;
    }

    fn isPeer(g: *Gen, x: *const parse.Element, at: *const parse.Attr, path: []const u8, ty: []const u8) bool {
        if (!std.mem.eql(u8, x.tag.text(g.src), "input")) return false;
        var bound = false;
        var has_value = false;
        var same_type = false;
        for (x.attrs) |*a| {
            if (a.form == .plain) {
                const name = a.name.text(g.src);
                if (std.mem.eql(u8, name, "value") and a.value != .none and a.value != .mixed) has_value = true;
                if (std.mem.eql(u8, name, "type") and a.value == .text) same_type = std.mem.eql(u8, a.value.text.text(g.src), ty);
            } else if (g.attrKind(a.*) == .bind and std.mem.eql(u8, a.prefix, at.prefix) and std.mem.eql(u8, a.arg.text(g.src), at.arg.text(g.src)) and a.value == .expr) {
                bound = std.mem.eql(u8, std.mem.trim(u8, g.src[a.value.expr.span.start..a.value.expr.span.end], " \t\r\n"), path);
            }
        }
        return bound and has_value and same_type;
    }

    fn peerParts(g: *Gen, nodes: []const parse.Node, at: *const parse.Attr, own: *const parse.Element, path: []const u8, subs: []const OptSub, parts: *std.ArrayList(OptPart), found: *bool) E!void {
        const ty = for (own.attrs) |*a| {
            if (a.form == .plain and a.value == .text and std.mem.eql(u8, a.name.text(g.src), "type")) break a.value.text.text(g.src);
        } else "";
        for (nodes) |*n| switch (n.*) {
            .element => |*x| {
                if (g.isPeer(x, at, path, ty)) {
                    if (x.open == own.open) found.* = true;
                    try parts.append(g.a, .{ .b = try g.peerValue(x, subs), .item = true });
                } else try g.peerParts(x.kids, at, own, path, subs, parts, found);
            },
            .each => |*x| {
                var inner: std.ArrayList(OptPart) = .empty;
                const name = try g.print("boink_o{d}", .{subs.len});
                const iname = try g.print("boink_i{d}", .{subs.len});
                const more = try g.a.alloc(OptSub, subs.len + 1 + @as(usize, @intFromBool(x.index != null)));
                @memcpy(more[0..subs.len], subs);
                more[subs.len] = .{ .name = x.item.text(g.src), .to = name };
                if (x.index) |ix| more[subs.len + 1] = .{ .name = ix.text(g.src), .to = iname };
                try g.peerParts(x.body, at, own, path, more, &inner, found);
                if (inner.items.len == 0) continue;
                var p: Buf = .{};
                if (x.index != null) try p.s(g.a, "List.join(");
                try g.substCopy(&p, g.exprCode(x.src), subs);
                if (x.index != null) {
                    try p.f(g.a, ".map_with_index(|{s}, {s}| ", .{ name, iname });
                } else try p.f(g.a, ".join_map(|{s}| ", .{name});
                try p.buf(g.a, try g.listJoin(inner.items));
                try p.s(g.a, if (x.index != null) "))" else ")");
                try parts.append(g.a, .{ .b = p, .item = false });
            },
            .if_ => |*x| {
                for (x.arms) |*arm| try g.peerParts(arm.body, at, own, path, subs, parts, found);
                if (x.else_) |e| try g.peerParts(e, at, own, path, subs, parts, found);
            },
            .key => |*x| try g.peerParts(x.body, at, own, path, subs, parts, found),
            else => {},
        };
    }

    fn optionBlock(g: *Gen, pos: u32, b: *const schemam.Bind) E!void {
        return g.fail(pos, "BIND TYPE", "The options of a typed `bind:` are `<{s}>` elements, also inside other elements and `{{#each}}` blocks: boink keys each by its place in that list. Write the options of this block with an `{{#each}}`, or bind a `Str`.", .{b.options});
    }

    /// The code `c` copied into `b`, each free name of `subs` replaced (an `{#each}` item
    /// becomes the lambda parameter of `optionParts`). With no substitution the copy keeps
    /// its map.
    fn substCopy(g: *Gen, b: *Buf, c: Code, subs: []const OptSub) !void {
        var any = false;
        for (c.toks, 0..) |t, i| if (t.kind == .lower and (i == 0 or c.toks[i - 1].kind != .dot)) {
            for (subs) |x| if (std.mem.eql(u8, c.buf[t.start..t.end], x.name)) {
                any = true;
            };
        };
        if (!any) return b.code(g.a, c, c.start, c.end);
        var last: u32 = c.start;
        for (c.toks, 0..) |t, i| {
            if (t.kind != .lower or (i > 0 and c.toks[i - 1].kind == .dot)) continue;
            if (i + 1 < c.toks.len and c.toks[i + 1].kind == .colon) continue;
            const to = for (subs) |x| {
                if (std.mem.eql(u8, c.buf[t.start..t.end], x.name)) break x.to;
            } else continue;
            try b.s(g.a, c.buf[last..t.start]);
            try b.s(g.a, to);
            last = t.end;
        }
        try b.s(g.a, c.buf[last..c.end]);
    }

    /// The static text `t` of an attribute as a Roc `Str` literal, mapped to the quoted text.
    fn literal(g: *Gen, t: parse.Span) !Code {
        var c = try g.synth(try g.strLit(try decode(g.a, t.text(g.src))));
        const quoted = t.start > 0 and t.end < g.src.len and (g.src[t.start - 1] == '"' or g.src[t.start - 1] == '\'');
        const from = if (quoted) t.start - 1 else t.start;
        const len = if (quoted) t.end + 1 - from else t.end - t.start;
        const runs = try g.a.alloc(Run, 1);
        runs[0] = .{ .at = 0, .src = from, .len = @min(len, c.end) };
        c.runs = runs;
        return c;
    }

    /// `tag` with the static attribute of `when`: `tag attr="text"`.
    fn whenText(g: *Gen, tag: []const u8, when: schemam.Match) ![]const u8 {
        return if (when.attr.len == 0) tag else if (when.text.len == 0) g.print("{s} {s}", .{ tag, when.attr }) else g.print("{s} {s}=\"{s}\"", .{ tag, when.attr, when.text });
    }

    /// The attribute `name` of `el` is the hole `attr` of a `bind:` entry on `el`: the entry
    /// reads it, so it is not a hole of the element.
    fn bindReads(g: *Gen, el: *const parse.Element, name: []const u8) !bool {
        for (el.attrs) |x| if (g.attrKind(x) == .bind) {
            // The entry that the bind's field type picks (FM11: a typed dropdown reads `values`).
            const ty = try g.bindType(&x);
            const b = g.opts.schema.bindOfType(el.tag.text(g.src), x.arg.text(g.src), try g.statics(el), if (ty) |t| t.kind else null) orelse continue;
            if (b.refuse.len == 0 and b.attr.len > 0 and std.mem.eql(u8, b.attr, name)) return true;
        };
        return false;
    }

    /// No entry for `bind:name` on `tag`, whose static attributes are `st`.
    fn noBind(g: *Gen, at: *const parse.Attr, tag: []const u8, st: []const schemam.Match) E {
        const sc = g.opts.schema;
        const arg = at.arg.text(g.src);
        const title = try upper(g.a, at.prefix);
        // The name is on this tag with some static attribute only (a `when`).
        var whens: std.ArrayList([]const u8) = .empty;
        var when_attr: []const u8 = "";
        for (sc.bind) |b| if (b.refuse.len == 0 and b.when.attr.len > 0 and std.mem.eql(u8, b.name, arg) and std.mem.eql(u8, b.tag, tag)) {
            try whens.append(g.a, try g.whenText(tag, b.when));
            when_attr = b.when.attr;
        };
        if (whens.items.len > 0) {
            const on = try schemam.listText(g.a, whens.items, "<", ">");
            for (st) |x| if (std.mem.eql(u8, x.attr, when_attr))
                return g.fail(at.name.start, title, "`{s}:{s}` is on {s}, not on `{s}=\"{s}\"`.", .{ at.prefix, arg, on, x.attr, x.text });
            return g.fail(at.name.start, title, "`{s}:{s}` is on {s}: this `<{s}>` has no static `{s}`.", .{ at.prefix, arg, on, tag, when_attr });
        }
        // The elements that have this name.
        var tags: std.ArrayList([]const u8) = .empty;
        for (sc.bind) |b| if (b.refuse.len == 0 and std.mem.eql(u8, b.name, arg)) try tags.append(g.a, try g.whenText(b.tag, b.when));
        // The names this element has.
        var names: std.ArrayList([]const u8) = .empty;
        for (sc.bind) |b| if (b.tag.len == 0 or std.mem.eql(u8, b.tag, tag)) {
            const r = sc.bindOf(tag, b.name, st) orelse continue;
            if (r.refuse.len > 0) continue;
            for (names.items) |n| {
                if (std.mem.eql(u8, n, b.name)) break;
            } else try names.append(g.a, b.name);
        };
        if (names.items.len == 0) {
            // No entry for this element (a schema with entries per element, as DVUI's):
            // name the elements that have this one.
            const where = if (tags.items.len == 0)
                try g.print("The {s} target has no `{s}:{s}`.", .{ sc.name, at.prefix, arg })
            else
                try g.print("`{s}:{s}` is on {s}.", .{ at.prefix, arg, try schemam.listText(g.a, tags.items, "<", ">") });
            return g.fail(at.name.start, title, "`{s}:{s}`: `<{s}>` has no `{s}:` entry in the {s} target. {s}", .{ at.prefix, arg, tag, at.prefix, sc.name, where });
        }
        const elsewhere = if (tags.items.len == 0) "" else try g.print(" `{s}:{s}` is on {s}.", .{ at.prefix, arg, try schemam.listText(g.a, tags.items, "<", ">") });
        return g.fail(at.name.start, title, "`{s}:{s}`: version 1 has {s}.{s}", .{ at.prefix, arg, try schemam.listText(g.a, names.items, try g.print("{s}:", .{at.prefix}), ""), elsewhere });
    }

    /// A handler with no `|name|` before its statements (4.5): the message, at the attribute,
    /// shows the start rewritten. `|event|` when the body reads `event` (the old implicit
    /// name, so the body stays as it is), else `|_|`.
    fn noParam(g: *Gen, at: *const parse.Attr) E {
        const e = at.value.expr;
        const name = at.name.text(g.src);
        if (e.toks.len > 0 and e.toks[0].kind == .pipe)
            return g.fail(e.toks[0].start, "HANDLER PARAMETER", "A handler has the event's parameter, a name or `_` when the handler does not read the event, and optionally its `Ctx` parameter: `{s}={{|e| ...}}` or `{s}={{|e, ctx| ...}}`.", .{ name, name });
        var reads = false;
        for (e.toks, 0..) |t, k| {
            if (isWord(g.src, t, "event") and (k == 0 or e.toks[k - 1].kind != .dot)) reads = true;
        }
        const body = e.span.text(g.src);
        const line = body[0 .. std.mem.indexOfScalar(u8, body, '\n') orelse body.len];
        const short = if (line.len > 40) try g.print("{s} ...", .{line[0..40]}) else if (line.len < body.len) try g.print("{s} ...", .{line}) else line;
        return g.fail(at.name.start, "HANDLER PARAMETER", "`{s}` needs a parameter before its statements: write `{s}={{|{s}| {s}}}`. The parameter names the event data in the body; `|_|` when the handler does not read it (there is no implicit `event` since boink 0.15.0).", .{ name, name, if (reads) "event" else "_", short });
    }

    /// The binding of a handler's event data: the parameter `|e|` (none for `|_|`), or the
    /// internal name of a `bind:` handler. `value`: the subscription's `event` expression
    /// (`BindKind.event`). With `check`, the parameter's name must be free (4.4, pass 1).
    fn pushParam(g: *Gen, at: *const parse.Attr, value: []const u8, check: bool) E!void {
        if (g.attrKind(at.*) == .bind) return g.scope.append(g.a, .{ .name = bind_event, .kind = .{ .event = value } });
        const p = at.param.?;
        const name = p.text(g.src);
        if (!std.mem.eql(u8, name, "_")) {
            if (check) try g.paramName(name, p.start);
            try g.scope.append(g.a, .{ .name = name, .kind = .{ .event = value } });
        }
        // The handler's `Ctx` (4.5.1): at the root `boink_ctx`, in an item the item's.
        const c = at.ctx orelse return;
        const cname = c.text(g.src);
        if (std.mem.eql(u8, cname, "_")) return;
        // RT2: in a page or layout the `Ctx` is the root's, in an item too (no zoom).
        var each = if (g.opts.route != null) null else g.innermostEach();
        // IT1: an item that is not a place has no zoom: its `Ctx` is the root's, its writes are
        // root writes.
        if (each) |id| if (g.eachReadOnly(id) and g.eachPart(id) == null and !g.eachPay(id)) {
            each = null;
        };
        if (check) {
            if (std.mem.eql(u8, cname, name)) return g.fail(c.start, "NAME CLASH", "`{s}` is both parameters of this handler: rename one.", .{name});
            try g.paramName(cname, c.start);
            if (g.pureComponent()) return g.fail(c.start, "COMPONENT", "A handler with a `Ctx` parameter in a component: not yet, the handlers of a component are pure for now.", .{});
            // AW6.4, JF5: the item's `Ctx` would write an item that is constant in its part,
            // or whose place does not stay when the case changes.
            if (each) |id| if (g.eachPay(id)) {
                return g.fail(c.start, "MATCH EACH", "A `Ctx` parameter is not available in an item of an `{{#each}}` over a payload of a `{{:case}}` (version 1): a reply needs an item place that stays when the case changes. Use it in a handler outside the `{{#each}}`.", .{});
            } else if (g.eachPart(id) != null) {
                const item = g.eaches.items[id].item_name;
                return g.fail(c.start, "AWAIT EACH", "A `Ctx` parameter in an item of an `{{#each}}` over the value of an `{{#await}}` part: in an item, the `Ctx` is the item's, and the item is read-only (the value is constant in its part). Use it in a handler outside the `{{#each}}`, or keep the list in the model. A handler in the item may write model fields and read `{s}`.", .{item});
            };
        }
        try g.scope.append(g.a, .{ .name = cname, .kind = .{ .ctx = each } });
    }

    /// The handler names its `Ctx` (4.5.1): it is an act with a `Ctx`.
    fn hasCtxParam(g: *Gen, at: *const parse.Attr) bool {
        const c = at.ctx orelse return false;
        return !std.mem.eql(u8, c.text(g.src), "_");
    }

    /// A handler's parameter must not shadow a name (4.4): a model field, a prop, a reserved
    /// name, a template name. Both places in the message where boink knows them. A `<script>`
    /// name is checked at the end, with the template names (`g.names`).
    fn paramName(g: *Gen, name: []const u8, pos: u32) E!void {
        const what = "rename the parameter";
        if (lex.isKeyword(name)) return g.fail(pos, "HANDLER PARAMETER", "`{s}` is a Roc keyword: {s}.", .{ name, what });
        if (std.mem.startsWith(u8, name, "boink_")) return g.fail(pos, "NAME CLASH", "Names starting with `boink_` are for the generated code: {s}.", .{what});
        if (g.isField(name)) return g.fail(pos, "NAME CLASH", "`{s}` is the parameter of this handler and a field of `{s}` ({f}): {s}.", .{ name, g.model, g.diag.loc(g.fieldPos(name)), what });
        if (g.isProp(name)) return g.fail(pos, "NAME CLASH", "`{s}` is the parameter of this handler and a prop ({f}): {s}.", .{ name, g.diag.loc(g.fieldPos(name)), what });
        if (g.isReserved(name)) return g.fail(pos, "NAME CLASH", "`{s}` is the parameter of this handler and a name of the generated code ({s}): {s}, for example `{s}_arg`.", .{ name, reservedRole(name), what, name });
        if (g.resolve(name)) |b| if (b != .module_item) {
            var k = g.names.items.len;
            while (k > 0) {
                k -= 1;
                const np = g.names.items[k];
                if (std.mem.eql(u8, np.name, name)) return g.fail(pos, "NAME CLASH", "`{s}` is the parameter of this handler and a name of the template ({f}): {s}.", .{ name, g.diag.loc(np.pos), what });
            }
            return g.fail(pos, "NAME CLASH", "`{s}` is the parameter of this handler and is already bound here: {s}.", .{ name, what });
        };
        try g.names.append(g.a, .{ .name = name, .pos = pos });
    }

    /// The place of a field of the model or of `Props` in the `<script>`, as the scan gives
    /// it (a slice of the source), else the start of the file.
    fn fieldPos(g: *Gen, name: []const u8) u32 {
        const lists = [_][]const parse.Field{ g.fields, g.props };
        const base = @intFromPtr(g.src.ptr);
        for (lists) |l| for (l) |f| if (std.mem.eql(u8, f.name, name)) {
            const at = @intFromPtr(f.name.ptr);
            if (at >= base and at < base + g.src.len) return @intCast(at - base);
        };
        return 0;
    }

    // ---- P5/P6: analyse ----

    /// A name the user writes in a hole or a handler that starts with `boink_`: the generated
    /// code's own names start with it (GN1).
    fn checkBoinkNames(g: *Gen, buf: []const u8, toks: []const lex.Tok) E!void {
        for (toks) |t| if (t.kind == .lower and std.mem.startsWith(u8, buf[t.start..t.end], "boink_") and (t.start == 0 or buf[t.start - 1] != '.'))
            return g.fail(t.start, "NAME CLASH", "`{s}`: names starting with `boink_` are for the generated code: rename it.", .{buf[t.start..t.end]});
    }

    fn note(g: *Gen, c: Code, pos: u32) E!void {
        if (c.mapped) try g.checkBoinkNames(c.buf, c.toks);
        // A code alone is its own group: a constant it reads is checked with its other constants.
        const saved = g.group;
        const one = [_]Code{c};
        if (saved.len == 0) g.group = &one;
        defer g.group = saved;
        const us = try g.uses(c);
        for (us) |u| {
            if (c.mapped) try g.checkUnbound(u.name, u.start, c.buf, c.toks, false);
            try g.noteUse(c, us, u, usePos(c, u, pos), g.scope.items.len, 0);
        }
        try g.watchCode(c, pos);
    }

    /// `noteName` of the use `u` in `c`, or `noteModel`.
    fn noteUse(g: *Gen, c: Code, us: []const lex.Use, u: lex.Use, pos: u32, scope_len: usize, each_from: usize) E!void {
        if (!try g.noteModel(c, us, u, pos, scope_len, each_from)) try g.noteName(u.name, pos, scope_len, each_from);
    }

    /// `name` is accounted for (`accounted`) in `c`, in each code of `g.group`, and in the
    /// code of each constant that they read: the codes that one hole binds together.
    fn groupAccounted(g: *Gen, c: Code, name: []const u8, scope_len: usize) E!bool {
        const Item = struct { c: Code, scope_len: usize };
        var todo: std.ArrayList(Item) = .empty;
        try todo.append(g.a, .{ .c = c, .scope_len = scope_len });
        for (g.group) |x| try todo.append(g.a, .{ .c = x, .scope_len = g.scope.items.len });
        var i: usize = 0;
        while (i < todo.items.len) : (i += 1) {
            // A chain of constants that long: not followed.
            if (i >= max_paths) return false;
            const x = todo.items[i];
            const us = try g.uses(x.c);
            if (!accounted(x.c, us, name) or !accounted(x.c, us, "model")) return false;
            for (us) |v| if (g.resolveIn(v.name, x.scope_len)) |b| if (b == .const_) {
                const k = b.const_;
                for (todo.items) |y| {
                    if (y.c.buf.ptr == k.code.buf.ptr and y.c.start == k.code.start) break;
                } else try todo.append(g.a, .{ .c = k.code, .scope_len = k.scope_len });
            };
        }
        return true;
    }

    /// The codes of the attributes of `el` that one hole joins with `at` (`joinHole`), and
    /// the parts of each: the codes that `at`'s hole binds together.
    fn attrGroup(g: *Gen, el: *const parse.Element, at: *const parse.Attr) E![]const Code {
        const sc = g.opts.schema;
        const name = if (g.attrKind(at.*) == .hole) try g.holeName(sc.directive(at.prefix).?, at) else at.name.text(g.src);
        var out: std.ArrayList(Code) = .empty;
        for (el.attrs) |*x| {
            const join = if (g.attrKind(x.*) == .hole) (sc.directive(x.prefix).?.join and std.mem.eql(u8, try g.holeName(sc.directive(x.prefix).?, x), name)) else (g.attrKind(x.*) == .plain and std.mem.eql(u8, x.name.text(g.src), name));
            if (x != at and !join) continue;
            switch (x.value) {
                .expr => |e| try out.append(g.a, g.exprCode(e)),
                .mixed => |parts| for (parts) |p| if (p == .expr) try out.append(g.a, g.exprCode(p.expr)),
                else => {},
            }
        }
        return out.items;
    }

    /// The fields that the key or the filter `c` of an `{#each}` reads are key fields: a root
    /// write of one refreshes the keys. `f(model)` gives the fields that `f` reads (in a filter;
    /// `model` in a key is MODEL IN AN ITEM).
    fn keyFields(g: *Gen, c: Code) E!void {
        const us = try g.uses(c);
        for (us) |u| if (g.resolve(u.name)) |b| switch (b) {
            .field => |f| try g.key_fields.append(g.a, f),
            .model => {
                const at = tokAt(c.toks, u.start) orelse continue;
                const r = try g.argReads(c, us, at, at + 1 + 2 * u.path.len, u.path, g.scope.items.len) orelse continue;
                for (r.paths) |q| if (q.len > 0 and g.isField(q[0]) and !inList(g.key_fields.items, q[0])) try g.key_fields.append(g.a, q[0]);
            },
            else => {},
        };
    }

    /// EL1: place `p` goes through the item of each `id`: its root is that item, or the item
    /// of an each whose list is (in turn) in that item.
    fn throughItem(g: *Gen, p: Place, id: u32) bool {
        var r = g.underPay(p).root;
        while (r == .item) {
            if (r.item == id) return true;
            r = g.underPay(g.eaches.items[r.item].src).root;
        }
        return false;
    }

    /// Two paths overlap at a dot: they are equal, or one is the other and then `.` and more.
    fn overlap(x: []const u8, y: []const u8) bool {
        const n = @min(x.len, y.len);
        if (!std.mem.eql(u8, x[0..n], y[0..n])) return false;
        return x.len == y.len or (if (x.len > y.len) x[n] else y[n]) == '.';
    }

    /// Place `p` overlaps the list of each `id` (a place with no path: yes).
    fn overlapsList(g: *Gen, p: Place, id: u32) E!bool {
        const x = (try g.placePath(p)) orelse return true;
        const y = (try g.placePath(g.eaches.items[id].src)) orelse return true;
        return overlap(x, y);
    }

    fn addWatch(g: *Gen, id: u32, p: Place, pos: u32) E!void {
        const info = &g.eaches.items[id];
        // An outer field covers every path under it.
        if (p.root == .field and inList(info.outer.items, p.root.field)) return;
        // One path once: the items of two eaches over one list are one path (`placePath`).
        const path = try g.placePath(p);
        for (info.watch.items) |w| {
            if (w.eql(p)) return;
            if (path) |x| if (try g.placePath(w)) |y| if (std.mem.eql(u8, x, y)) return;
        }
        try info.watch.append(g.a, p);
        try info.watch_pos.append(g.a, pos);
    }

    /// EL1: a read of place `p` (null: no place, so all) in the items of the eaches entered so
    /// far. Each each that `p` does not go through watches it. A part value is constant.
    fn watchRead(g: *Gen, p: ?Place, pos: u32) E!void {
        if (p) |x| if (g.argOf(x)) |k| return g.argWatch(k, pos);
        const pl = p orelse {
            for (g.each_stack.items) |id| {
                const info = &g.eaches.items[id];
                if (info.watch_all == null) info.watch_all = pos;
            }
            return;
        };
        if (g.placePart(pl) != null) return;
        // IT1: an iterated list and its items are read through the reads of their source.
        if (g.placeIter(pl) != null) return;
        for (g.each_stack.items) |id| if (!g.throughItem(pl, id)) try g.addWatch(id, pl, pos);
    }

    /// EL1: the read places of the code `c` (with the codes of its hole, `g.group`), at the
    /// paths that the hole's read set has (`bindings`, `boundBits`).
    fn watchCode(g: *Gen, c: Code, pos: u32) E!void {
        if (g.each_stack.items.len == 0) return;
        const in_group = for (g.group) |x| {
            if (x.buf.ptr == c.buf.ptr and x.start == c.start) break true;
        } else false;
        try g.watchBound(try g.bindings(if (in_group) g.group else &.{c}, null), pos);
    }

    fn watchBound(g: *Gen, bs: []const Bound, pos: u32) E!void {
        for (bs) |b| {
            if (b.own) |own| try g.watchBound(own, pos);
            const paths = if (b.paths.items.len > 0) b.paths.items else &[_][]const []const u8{&.{}};
            for (paths) |q| switch (b.kind) {
                .field => |f| try g.watchRead(.{ .root = .{ .field = f }, .path = q }, pos),
                .item => |k| try g.watchRead(.{ .root = .{ .item = k }, .path = q }, pos),
                // `model.f...` names a field; `model` alone is all.
                .model => try g.watchRead(if (q.len > 0 and g.isField(q[0])) .{ .root = .{ .field = q[0] }, .path = q[1..] } else null, pos),
                .alias => |al| try g.watchRead(try g.placeIn(al.root, try g.concatPath(al.path, q), al.scope_len), pos),
                .prop => try g.watchRead(null, pos),
                // `selected` of each `k` in an item of an inner each: the inner eaches watch
                // the selection (its own items read it through `each_sel`).
                .selected => |k| {
                    const st = g.each_stack.items;
                    if (std.mem.lastIndexOfScalar(u32, st, k)) |at| for (st[at + 1 ..]) |id| try g.addWatch(id, g.eaches.items[k].sel.?, pos);
                },
                .const_ => |c| if (g.payPlaced(c)) try g.watchRead(.{ .root = .{ .payload = c.pay.? }, .path = q }, pos),
                // An index: the index mark (IX1). A constant's reads are in the list.
                .index, .event, .ctx, .part, .module_item, .barrier => {},
                .arg => |k| try g.argWatch(k, pos),
            };
        }
    }

    /// EL1: a write of place `p` in a handler in the items of the eaches entered so far. Its
    /// origin is the item, so an each whose list it can change, not through its item, watches
    /// it. Not the list of the innermost each itself: there the origin is the list (mode 1).
    fn watchWrite(g: *Gen, p: ?Place, pos: u32) E!void {
        const pl = p orelse return;
        const st = g.each_stack.items;
        for (st, 0..) |id, k| {
            if (g.throughItem(pl, id) or !try g.overlapsList(pl, id)) continue;
            if (k + 1 == st.len and pl.eql(g.eaches.items[id].src)) continue;
            try g.addWatch(id, pl, pos);
        }
    }

    fn noteOuter(g: *Gen, info: *EachInfo, fname: []const u8, pos: u32) E!void {
        if (inList(info.outer.items, fname)) return;
        try info.outer.append(g.a, fname);
        try info.outer_pos.append(g.a, pos);
    }

    /// `left(model)` in an item, when each path that the script function `left` reads
    /// starts with a field: each such field is an outer field, as when the item names it,
    /// but not the each's own list, which it watches at its paths (EL1, `watchCode`).
    /// false: not such a use.
    fn noteModel(g: *Gen, c: Code, us: []const lex.Use, u: lex.Use, pos: u32, scope_len: usize, each_from: usize) E!bool {
        g.item_why = "";
        if (g.each_stack.items.len <= each_from or !g.model_calls) return false;
        const b = g.resolveIn(u.name, scope_len) orelse return false;
        if (b != .model) return false;
        const at = tokAt(c.toks, u.start) orelse return false;
        if (!try g.groupAccounted(c, u.name, scope_len)) return false;
        const r = try g.argReads(c, us, at, at + 1 + 2 * u.path.len, u.path, scope_len) orelse return false;
        for (r.paths) |q| if (q.len == 0 or !g.isField(q[0])) {
            g.item_why = r.why;
            return false;
        };
        for (g.each_stack.items[each_from..]) |id| for (r.paths) |q| {
            const info = &g.eaches.items[id];
            // Its own list, as in `noteName`: the each watches the paths (EL1, `watchCode`).
            if (info.src.root == .field and std.mem.eql(u8, info.src.root.field, q[0])) continue;
            try g.noteOuter(info, q[0], pos);
        };
        return true;
    }

    /// A use of `name`: a field read inside an `{#each}` (from `each_from` on)
    /// is an outer field of that each.
    fn noteName(g: *Gen, name: []const u8, pos: u32, scope_len: usize, each_from: usize) E!void {
        const b = g.resolveIn(name, scope_len) orelse return;
        switch (b) {
            .model => {
                if (g.component) return g.noModel(pos);
                if (g.each_stack.items.len > each_from) {
                    // DS3: an argument of a script function that boink could not follow says why.
                    if (g.item_why.len > 0) return g.fail(pos, "MODEL IN AN ITEM", "`model` in an `{{#each}}` item reads everything: name the fields it uses. Here the call reads all ({s}).", .{g.item_why});
                    return g.fail(pos, "MODEL IN AN ITEM", "`model` in an `{{#each}}` item reads everything: name the fields it uses.", .{});
                }
            },
            .field => |fname| for (g.each_stack.items[@min(each_from, g.each_stack.items.len)..]) |id| {
                const info = &g.eaches.items[id];
                if (info.src.root == .field and std.mem.eql(u8, info.src.root.field, fname)) continue;
                try g.noteOuter(info, fname, pos);
            },
            .const_ => |c| if (c.each_from) |ef| {
                const us = try g.uses(c.code);
                for (us) |u| try g.noteUse(c.code, us, u, usePos(c.code, u, pos), c.scope_len, @max(ef, each_from));
            },
            .alias => |al| try g.noteName(al.root, pos, al.scope_len, each_from),
            else => {},
        }
    }

    /// `model` in a component (CB1): a component has no model, only its bindable props.
    fn noModel(g: *Gen, pos: u32) E {
        if (g.fields.len == 0) return g.fail(pos, "COMPONENT", "`model` in a component: a component has no model, and this one declares no bindable props (`Binds : {{ ... }}`).", .{});
        var names: std.ArrayList([]const u8) = .empty;
        for (g.fields) |fl| try names.append(g.a, try g.print("`{s}`", .{fl.name}));
        return g.fail(pos, "COMPONENT", "`model` in a component: a component has no model. Read and write its bindable props by name ({s}).", .{try joinAnd(g.a, names.items)});
    }

    fn noteBody(g: *Gen, body: *const Body, pos: u32) E!void {
        for (body.leaves) |lf| switch (lf.kind) {
            .write => |w| {
                try g.payWrite(w.target.root, w.target.pos);
                try g.partWrite(try g.place(w.target.root, w.target.path), w.target.pos, "This handler");
                try g.noteName(w.target.root, w.target.pos, g.scope.items.len, 0);
                try g.watchWrite(try g.place(w.target.root, w.target.path), w.target.pos);
            },
            .model => {
                if (g.component) return g.noModel(lf.pos);
                if (g.each_stack.items.len > 0) return g.fail(lf.pos, "MODEL IN AN ITEM", "`model = ...` in an `{{#each}}` item: write a field or the item.", .{});
            },
            .drop => |t| {
                try g.payWrite(t.root, t.pos);
                try g.partWrite(try g.place(t.root, &.{}), t.pos, "`drop`");
                try g.noteName(t.root, t.pos, g.scope.items.len, 0);
                try g.watchWrite(try g.place(t.root, &.{}), t.pos);
            },
            .select => |p| {
                const ok = g.each_stack.items.len > 0 and g.eaches.items[g.each_stack.items[g.each_stack.items.len - 1]].sel != null;
                if (!ok) return g.fail(p, "SELECT", "`select` is for an item of an `{{#each ... select={{field}}}}`.", .{});
            },
        };
        if (body.mapped) try g.checkBoinkNames(body.buf, body.toks);
        const c: Code = .{ .buf = body.buf, .start = body.start, .end = body.end, .toks = body.toks, .mapped = body.mapped };
        const saved = g.group;
        const one = [_]Code{c};
        g.group = &one;
        defer g.group = saved;
        for (body.uses) |u| {
            if (body.mapped) try g.checkUnbound(u.name, u.start, body.buf, body.toks, true);
            try g.noteUse(c, body.uses, u, usePos(c, u, pos), g.scope.items.len, 0);
        }
    }

    fn templateName(g: *Gen, name: []const u8, pos: u32, what: []const u8) E!void {
        // AW8: a generated name gets its role in the generated code and another name.
        if (g.isReserved(name))
            return g.fail(pos, "NAME CLASH", "`{s}` is a name of the generated code ({s}): name the {s} differently, for example `{s}_{s}`.", .{ name, reservedRole(name), what, name, what });
        if (std.mem.startsWith(u8, name, "boink_"))
            return g.fail(pos, "NAME CLASH", "Names starting with `boink_` are for the generated code: name the {s} differently.", .{what});
        if (g.isField(name) or g.resolve(name) != null)
            return g.fail(pos, "NAME CLASH", "`{s}` is already bound here: name the {s} differently.", .{ name, what });
        try g.names.append(g.a, .{ .name = name, .pos = pos });
    }

    /// The key of an `{#each}` as text, for the fixes in the messages of a read-only each.
    fn eachKeyHint(g: *const Gen, ea: *const parse.Each) []const u8 {
        return ea.key.?.span.text(g.src);
    }

    /// IT1: the List path that an `{#each}` source `toks` is: a path of the model or of an
    /// item, the value of an `{#await}` part or a slot argument, that is not of a known type
    /// other than `List(...)`. null: the each iterates the value (`iter`), read-only.
    fn listSource(g: *Gen, toks: []const lex.Tok) !?struct { place: Place, root: []const u8 } {
        const sp = try g.asPath(g.src, toks) orelse return null;
        // A part value (AW6.4): a read-only list, constant in its part.
        const part_src: ?Place = if (g.resolve(sp.root)) |b| switch (b) {
            .part => |k| Place{ .root = .{ .part = k }, .path = sp.path },
            // A slot argument (C4): a read-only list.
            .arg => |k| Place{ .root = .{ .arg = k }, .path = sp.path },
            else => null,
        } else null;
        const pl = part_src orelse try g.place(sp.root, sp.path) orelse return null;
        if (pl.root == .model) return null;
        var ty: ?[]const u8 = switch (pl.root) {
            .field => |fname| g.fieldType(fname),
            .item => |j| g.eaches.items[j].item_type,
            else => null,
        };
        for (pl.path) |seg| ty = if (ty) |t| try g.fieldOfType(t, seg) else null;
        if (ty) |t0| {
            var t = t0;
            for (g.aliases) |al| if (std.mem.eql(u8, al.name, t)) {
                t = al.body;
            };
            if (!std.mem.startsWith(u8, t, "List(")) return null;
        }
        return .{ .place = pl, .root = sp.root };
    }

    fn pushEach(g: *Gen, ea: *const parse.Each) E!u32 {
        const id = g.each_counter;
        g.each_counter += 1;
        if (id < g.eaches.items.len) return id; // pass 2: already analysed
        if (ea.key == null) return g.fail(ea.open, "EACH", "`{{#each}}` needs a key: `{{#each todos as todo (todo.id)}}`.", .{});
        const bad = "`{{#each {s}}}`: the source must be a field path, so a write can find the item, or a path with `.keep_if(f)`.";
        // A derived index list (5.12): `path.keep_if(f)` at the end of the source.
        var src_toks: []const lex.Tok = ea.src.toks;
        var keep: ?Code = null;
        const nt = src_toks.len;
        if (nt >= 4 and src_toks[nt - 1].kind == .rparen) {
            var k: usize = 1;
            while (k + 2 < nt) : (k += 1) {
                if (src_toks[k].kind == .dot and isWord(g.src, src_toks[k + 1], "keep_if") and src_toks[k + 2].kind == .lparen and lex.matching(src_toks, k + 2) == nt - 1) {
                    if (k + 3 == nt - 1) return g.fail(src_toks[k + 1].start, "EACH SOURCE", "`keep_if` needs a function: `todos.keep_if(|t| !t.done)`.", .{});
                    keep = codeOf(g.src, src_toks[k + 3 .. nt - 1], true);
                    src_toks = src_toks[0..k];
                    break;
                }
            }
        }
        // IT1: a List path is a list each (its items are places); any other value with `iter`
        // is iterated: `List.from_iter((SRC).iter())`, read-only.
        var iter_code: ?Code = null;
        var src: Place = undefined;
        var sp_root: []const u8 = "";
        if (try g.listSource(src_toks)) |lp| {
            src = lp.place;
            sp_root = lp.root;
        } else if (keep != null) {
            return g.fail(ea.src.span.start, "EACH SOURCE", bad, .{ea.src.span.text(g.src)});
        } else {
            iter_code = g.exprCode(ea.src);
            src = .{ .root = .{ .iter = id }, .path = &.{} };
        }
        const is_iter = iter_code != null;
        if (!is_iter and g.placePart(src) != null) {
            if (ea.select) |se| return g.fail(se.span.start, "AWAIT EACH", "`select=` on an `{{#each}}` over `{s}`, the value of an `{{#await}}` part: the list is constant in its part, so its items are read-only, and the selection helpers write through the item. Keep the selected key in a model field (`picked = {s}.id` in a handler of the item).", .{ sp_root, ea.item.text(g.src) });
            if (ea.window) |we| return g.fail(we.span.start, "AWAIT EACH", "`window=` on an `{{#each}}` over `{s}`, the value of an `{{#await}}` part: a windowed list is a root field of the model.", .{sp_root});
        }
        if (!is_iter and g.placeArg(src)) {
            if (ea.select) |se| return g.fail(se.span.start, "SLOT", "`select=` on an `{{#each}}` over `{s}`, a slot argument: slot arguments are read-only, and the selection helpers write through the item. Keep the selected key in a model field (`picked = {s}.id` in a handler of the item).", .{ sp_root, ea.item.text(g.src) });
            if (ea.window) |we| return g.fail(we.span.start, "SLOT", "`window=` on an `{{#each}}` over `{s}`, a slot argument: a windowed list is a root field of the model.", .{sp_root});
        }
        // IT1: only a List path with a plain item name has writable items.
        if (is_iter or ea.pat != null) {
            const why = if (is_iter) "a value with `iter` that is not a List field" else "a pattern";
            if (ea.select) |se| return g.fail(se.span.start, "EACH WRITE", "`select=` on `{{#each {s}}}`, {s}: its items are read-only, and the selection helpers write through the item. Keep the selected key in a field and test it: `onclick={{|_| picked = {s}}}` and `class:selected={{picked == {s}}}`.", .{ ea.src.span.text(g.src), why, g.eachKeyHint(ea), g.eachKeyHint(ea) });
            if (ea.window) |we| return g.fail(we.span.start, "WINDOW", "`window=` on `{{#each {s}}}`, {s}: a windowed each is over a root List field of the model, with a plain item name.", .{ ea.src.span.text(g.src), why });
            if (keep != null) return g.fail(ea.pat.?.span.start, "EACH PATTERN", "A pattern with `keep_if`: the kept items are places that a write reaches by their index in the source list, and a pattern makes the items read-only. Iterate the kept list: `{{#each {s}.iter() as {s} ({s})}}`.", .{ ea.src.span.text(g.src), ea.item.text(g.src), g.eachKeyHint(ea) });
        }
        const pat_names: []const PatName = if (ea.pat) |pe| try g.patBinders(pe.toks) else &.{};
        const item_name = if (ea.pat != null) try g.print("boink_ei{d}", .{id}) else ea.item.text(g.src);
        if (ea.pat != null) {
            for (pat_names, 0..) |b, k| {
                for (pat_names[0..k]) |c| if (std.mem.eql(u8, c.name, b.name)) return g.fail(b.start, "EACH PATTERN", "`{s}` is bound twice in the pattern.", .{b.name});
                try g.templateName(b.name, b.start, "item");
            }
        } else try g.templateName(item_name, ea.item.start, "item");
        var info: EachInfo = .{ .node = ea, .depth = @intCast(g.each_stack.items.len), .item_name = item_name, .src = src, .keep = keep, .iter = iter_code, .pat = ea.pat, .pat_names = pat_names };
        if (iter_code) |ic| {
            // The names the source reads, bound where the each is (outside its item).
            info.iter_b = try g.bindings(&.{ic}, null);
        }
        if (g.cn_stack.items.len > 0) info.cn_top = g.cn_stack.items[g.cn_stack.items.len - 1].top;
        {
            // The item fields the key reads: `t.f` for each use of the item `t`; `t` alone is whole.
            const kt = ea.key.?.toks;
            if (ea.pat != null) info.key_whole = true else for (kt, 0..) |t, k| {
                if (!isWord(g.src, t, item_name) or (k > 0 and kt[k - 1].kind == .dot)) continue;
                if (k + 2 < kt.len and kt[k + 1].kind == .dot and kt[k + 2].kind == .lower) {
                    try info.key_item.append(g.a, g.src[kt[k + 2].start..kt[k + 2].end]);
                } else info.key_whole = true;
            }
        }
        if (ea.index) |ix| {
            if (keep != null) return g.fail(ix.start, "EACH", "An index with `keep_if`: the item's env holds its index in the source list, not its place among the kept items. Drop the index, or number the kept items by iterating them: `{{#each {s}.keep_if({s}).iter() as {s}, {s} ({s})}}` (read-only).", .{ g.src[src_toks[0].start..src_toks[src_toks.len - 1].end], keep.?.text(), ea.item.text(g.src), ix.text(g.src), g.eachKeyHint(ea) });
            try g.templateName(ix.text(g.src), ix.start, "index");
            info.index_name = ix.text(g.src);
            // The keys hole maps the items only (`.map(|x| key)`): the index is not bound
            // there, and a key by index gives each place, not each item, an identity.
            for (try g.uses(g.exprCode(ea.key.?))) |u| {
                if (std.mem.eql(u8, u.name, info.index_name.?)) return g.fail(u.start, "EACH KEY", "The key reads the index `{s}`: a key by index follows the place, not the item, and the keys hole does not bind the index. Key by a field of the item (`({s}.id)`).", .{ u.name, item_name });
            }
        }
        if (ea.select) |se| {
            const pp = try g.asPath(g.src, se.toks) orelse return g.fail(se.span.start, "SELECT", "`select={{...}}` takes the field that holds the selected key.", .{});
            info.sel = try g.place(pp.root, pp.path) orelse return g.fail(se.span.start, "SELECT", "`{s}` is not a model field or an item.", .{pp.root});
            if (std.mem.eql(u8, item_name, "selected")) return g.fail(ea.item.start, "NAME CLASH", "In an `{{#each ... select=}}`, `selected` is the item's flag: name the item differently.", .{});
            // The key may use only the item: the selection helpers bind only it.
            for (try g.uses(g.exprCode(ea.key.?))) |u| {
                if (std.mem.eql(u8, u.name, item_name)) continue;
                if (g.resolve(u.name) != null) return g.fail(u.start, "SELECT", "The key of an `{{#each ... select=}}` may read only its item.", .{});
            }
        }
        if (ea.window) |we| {
            const p = try g.windowPlace(ea, info, we);
            if (g.opts.schema.window.?.mode == .lift) info.win = p;
        }
        // Types, when the script declares them.
        var ty: ?[]const u8 = switch (src.root) {
            .field => |fname| g.fieldType(fname),
            .item => |j| g.eaches.items[j].item_type,
            .model, .part, .payload, .arg, .iter => null,
        };
        for (src.path) |seg| ty = if (ty) |t| try g.fieldOfType(t, seg) else null;
        info.list_type = ty;
        if (ty) |t| {
            if (std.mem.startsWith(u8, t, "List(") and t[t.len - 1] == ')') info.item_type = t[5 .. t.len - 1];
        }
        if (src.root == .field and !inList(g.source_fields.items, src.root.field)) try g.source_fields.append(g.a, src.root.field);
        if (g.isStoredEach(info) and !inList(g.stored_fields.items, src.root.field)) try g.stored_fields.append(g.a, src.root.field);
        try g.eaches.append(g.a, info);
        return id;
    }

    /// An each that shows a root field index for index, outside any other each and any
    /// component (W5): it may get the stored mark, and edits of the field report to it.
    /// Not an inner each: its keys read the lists around it, so an edit of the outer list
    /// would reach every inner list (the host matches a report by the keys' read set).
    fn isStoredEach(g: *Gen, info: EachInfo) bool {
        return !g.component and info.depth == 0 and info.keep == null and info.win == null and info.src.root == .field and info.src.path.len == 0;
    }

    /// An each with the stored mark: a stored each, or one directly over a payload name of a
    /// `{#match}` case (JF5), outside any other each: an item write (`st.Loaded.1[].done`)
    /// does not call its keys. A payload list has no edit reports.
    fn markedEach(g: *Gen, info: EachInfo) bool {
        if (g.isStoredEach(info)) return true;
        return !g.component and info.depth == 0 and info.keep == null and info.win == null and info.src.root == .payload and info.src.path.len == 0;
    }

    /// Push the names an item sees: the item, its index, `selected`.
    fn pushItemScope(g: *Gen, id: u32) !usize {
        const info = g.eaches.items[id];
        const before = g.scope.items.len;
        try g.scope.append(g.a, .{ .name = info.item_name, .kind = .{ .item = id } });
        if (info.index_name) |ix| try g.scope.append(g.a, .{ .name = ix, .kind = .{ .index = id } });
        if (info.sel != null) try g.scope.append(g.a, .{ .name = "selected", .kind = .{ .selected = id } });
        try g.each_stack.append(g.a, id);
        try g.pushPattern(id);
        return before;
    }

    /// IT1: the names of the pattern of each `id`, each a read-only constant whose code reads
    /// its part of the hidden item name: `(id, u)` gives `id = boink_ei3.0`, `u = boink_ei3.1`.
    fn pushPattern(g: *Gen, id: u32) !void {
        const info = g.eaches.items[id];
        const pe = info.pat orelse return;
        const scope_len = g.scope.items.len;
        _ = pe;
        for (info.pat_names) |b| {
            const code = try g.synth(if (b.lam.len > 0) try g.print("(|{s}| boink_ep)({s})", .{ b.lam, info.item_name }) else try g.print("{s}{s}", .{ info.item_name, b.path }));
            try g.scope.append(g.a, .{ .name = b.name, .kind = .{ .const_ = .{ .code = code, .scope_len = scope_len, .each_from = g.each_stack.items.len, .pat = id } } });
        }
    }

    /// The names that the pattern `toks` of an `{#each}` binds, each with its access path from
    /// the item (`.name` for `{ name }` and `{ id: name }`) and, when a tuple is on the way, the
    /// pattern of that name alone (`(_, boink_ep)`): Roc cannot read `.1` of a tuple whose type
    /// is not known, and a pattern says it.
    fn patBinders(g: *Gen, toks: []const lex.Tok) ![]PatName {
        var out: std.ArrayList(PatName) = .empty;
        try g.patWalk(toks, "", "\x00", false, &out);
        return out.items;
    }

    /// `wrap` is the pattern around the part `toks`, with `\x00` where it goes.
    fn patWalk(g: *Gen, toks: []const lex.Tok, prefix: []const u8, wrap: []const u8, tuple: bool, out: *std.ArrayList(PatName)) !void {
        if (toks.len == 0) return;
        switch (toks[0].kind) {
            .lower => {
                const name = g.src[toks[0].start..toks[0].end];
                if (lex.isKeyword(name) or name[0] == '_') return;
                const lam = try std.mem.replaceOwned(u8, g.a, wrap, "\x00", "boink_ep");
                try out.append(g.a, .{ .name = name, .start = toks[0].start, .path = prefix, .lam = if (tuple) lam else "" });
            },
            .lparen, .lbrace => {
                const close = lex.matching(toks, 0) orelse return;
                const inner = toks[1..close];
                const record = toks[0].kind == .lbrace;
                // The parts of the pattern, split at the commas of its level.
                var parts: std.ArrayList([]const lex.Tok) = .empty;
                var k: usize = 0;
                while (k < inner.len) {
                    const end = lex.findTop(inner, k, .comma) orelse inner.len;
                    if (end > k) try parts.append(g.a, inner[k..end]);
                    k = end + 1;
                }
                // `(x)` is `x` in parentheses, not a tuple.
                if (!record and parts.items.len == 1) return g.patWalk(parts.items[0], prefix, wrap, tuple, out);
                for (parts.items, 0..) |part, idx| {
                    if (record) {
                        if (part[0].kind == .dotdot) continue;
                        const field = g.src[part[0].start..part[0].end];
                        const sub = try g.print("{{ {s}: \x00, .. }}", .{field});
                        const w = try std.mem.replaceOwned(u8, g.a, wrap, "\x00", sub);
                        const fp = try g.print("{s}.{s}", .{ prefix, field });
                        if (part.len > 2 and part[1].kind == .colon) {
                            try g.patWalk(part[2..], fp, w, tuple, out);
                        } else if (part.len == 1) try g.patWalk(part, fp, w, tuple, out);
                    } else {
                        var sub: std.ArrayList(u8) = .empty;
                        try sub.append(g.a, '(');
                        for (0..parts.items.len) |j| {
                            if (j > 0) try sub.appendSlice(g.a, ", ");
                            try sub.appendSlice(g.a, if (j == idx) "\x00" else "_");
                        }
                        try sub.append(g.a, ')');
                        const w = try std.mem.replaceOwned(u8, g.a, wrap, "\x00", sub.items);
                        try g.patWalk(part, try g.print("{s}.{d}", .{ prefix, idx }), w, true, out);
                    }
                }
            },
            else => {},
        }
    }

    fn popItemScope(g: *Gen, before: usize) void {
        _ = g.each_stack.pop();
        g.scope.shrinkRetainingCapacity(before);
    }

    fn fieldOfType(g: *Gen, ty: []const u8, field: []const u8) !?[]const u8 {
        var t = ty;
        for (g.aliases) |al| if (std.mem.eql(u8, al.name, ty)) {
            t = al.body;
        };
        const fs = (try parse.recordFields(g.a, t)) orelse return null;
        for (fs) |fl| if (std.mem.eql(u8, fl.name, field)) return fl.ty;
        return null;
    }

    fn findSnippet(g: *Gen, name: []const u8) ?*const parse.Snippet {
        for (g.snippets) |s| if (std.mem.eql(u8, s.name.text(g.src), name)) return s;
        return null;
    }

    const RenderKind = union(enum) {
        snippet: struct { snip: *const parse.Snippet, args: []const []const lex.Tok },
        raw: struct { code: Code, at: ?Place },
        slot: struct { idx: u32, fallback: ?[]const parse.Node, args: []const []const lex.Tok },
    };

    fn renderKind(g: *Gen, r: parse.Render) E!RenderKind {
        const t = r.e.toks;
        if (t.len >= 3 and t[0].kind == .lower and t[1].kind == .lparen and lex.matching(t, 1) == t.len - 1) {
            const name = g.src[t[0].start..t[0].end];
            var args: std.ArrayList([]const lex.Tok) = .empty;
            var k: usize = 2;
            while (k < t.len - 1) {
                const end = lex.findTop(t[0 .. t.len - 1], k, .comma) orelse t.len - 1;
                if (end > k) try args.append(g.a, t[k..end]);
                k = end + 1;
            }
            if (g.findSnippet(name)) |snip| {
                if (args.items.len != snip.params.len)
                    return g.fail(r.e.span.start, "RENDER", "`{s}` takes {d} arguments, not {d}.", .{ name, snip.params.len, args.items.len });
                if (r.fallback != null)
                    return g.fail(r.open, "RENDER", "`{s}` is a snippet of this template, so it has no fallback: write `{{@render {s}(...)}}`. `{{#render}}` renders a slot of a component.", .{ name, name });
                return .{ .snippet = .{ .snip = snip, .args = args.items } };
            }
            // Not a snippet of the template: a slot of a component (JF7).
            if (g.component) {
                for (g.own_slots, 0..) |sl, i| if (std.mem.eql(u8, sl.name, name)) {
                    if (args.items.len != sl.params) return g.fail(r.e.span.start, "SLOT", "The slot `{s}` takes {d} arguments here, not {d}: each render of a slot gives it the same number.", .{ name, sl.params, args.items.len });
                    return .{ .slot = .{ .idx = @intCast(i), .fallback = r.fallback, .args = args.items } };
                };
                return g.fail(r.open, "SLOT", "`{s}` is not a snippet of this template, so it is a slot: render it as `{{@render {s}()}}`.", .{ name, name });
            }
            if (r.fallback != null) return g.fail(r.open, "RENDER", "`{{#render {s}(...)}}` renders a slot, and only a component has slots: this template has no snippet `{s}`.", .{ name, name });
        }
        // A plain Roc view: `{@render Foo.view}` or `{@render Foo.view at path}`.
        if (g.component or g.each_stack.items.len > 0)
            return g.fail(r.e.span.start, "RENDER", "A plain Roc view goes at the top level of an app template (version 2): not in an `{{#each}}` or a component.", .{});
        var view_end = t.len;
        var at: ?Place = null;
        for (t, 0..) |tok, k| if (isWord(g.src, tok, "at") and k > 0) {
            const pp = try g.asPath(g.src, t[k + 1 ..]) orelse return g.fail(tok.start, "RENDER", "`at` takes a field path.", .{});
            at = try g.place(pp.root, pp.path) orelse return g.fail(tok.start, "RENDER", "`{s}` is not a model field.", .{pp.root});
            if (at.?.root != .field) return g.fail(tok.start, "RENDER", "`at` takes a field path of the model.", .{});
            view_end = k;
            break;
        };
        if (view_end == 0) return g.fail(r.e.span.start, "RENDER", "Expected `{{@render name(args)}}` or `{{@render Module.view at path}}`.", .{});
        const code = codeOf(g.src, t[0..view_end], true);
        for (try g.uses(code)) |u| if (g.resolve(u.name) != null)
            return g.fail(u.start, "RENDER", "A plain Roc view is built one time: it cannot read `{s}`. Use `at path` to give it a part of the model.", .{u.name});
        return .{ .raw = .{ .code = code, .at = at } };
    }

    /// Push the arguments of a snippet call; returns the scope length to restore.
    fn pushSnippet(g: *Gen, snip: *const parse.Snippet, args: []const []const lex.Tok, pos: u32) E!usize {
        const name = snip.name.text(g.src);
        if (inList(g.snip_stack.items, name)) return g.fail(pos, "RENDER", "`{s}` renders itself: snippets cannot be recursive (they are expanded in place).", .{name});
        try g.snip_stack.append(g.a, name);
        const len0 = g.scope.items.len;
        var binds: std.ArrayList(Binding) = .empty;
        for (snip.params, args) |param, arg| {
            const pname = param.text(g.src);
            if (try g.asPath(g.src, arg)) |pp| {
                if (try g.place(pp.root, pp.path) != null) {
                    try binds.append(g.a, .{ .name = pname, .kind = .{ .alias = .{ .root = pp.root, .path = pp.path, .scope_len = len0 } } });
                    continue;
                }
            }
            try binds.append(g.a, .{ .name = pname, .kind = .{ .const_ = .{ .code = codeOf(g.src, arg, true), .scope_len = len0, .each_from = g.each_stack.items.len } } });
        }
        try g.scope.append(g.a, .{ .name = "", .kind = .barrier });
        try g.scope.appendSlice(g.a, binds.items);
        return len0;
    }

    /// The parameters of a snippet: not a parameter of the hole functions, and each one once. A
    /// parameter may have the name of a field or of a name of the caller, which the snippet does
    /// not see, and `model` or `ev`, which the hole functions do not have.
    fn snippetParams(g: *Gen, snip: *const parse.Snippet) E!void {
        for (snip.params, 0..) |param, k| {
            const name = param.text(g.src);
            if (std.mem.eql(u8, name, "_")) continue;
            if (std.mem.startsWith(u8, name, "boink_"))
                return g.fail(param.start, "NAME CLASH", "Names starting with `boink_` are for the generated code: name the snippet parameter differently.", .{});
            for (snip.params[0..k]) |q| if (std.mem.eql(u8, q.text(g.src), name))
                return g.fail(param.start, "NAME CLASH", "`{s}` is two parameters of the snippet `{s}`: rename one.", .{ name, snip.name.text(g.src) });
            try g.names.append(g.a, .{ .name = name, .pos = param.start });
        }
    }

    fn popSnippet(g: *Gen, len0: usize) void {
        g.scope.shrinkRetainingCapacity(len0);
        _ = g.snip_stack.pop();
    }

    fn analyse(g: *Gen, nodes: []const parse.Node) E!void {
        const saved = g.scope.items.len;
        defer g.scope.shrinkRetainingCapacity(saved);
        for (nodes) |*n| switch (n.*) {
            .element => |*el| {
                if (isComponentTag(el.tag.text(g.src))) {
                    try g.analyseComponent(el);
                    continue;
                }
                for (el.attrs) |*at| {
                    switch (g.attrKind(at.*)) {
                        .on, .bind => {
                            // `<boink:persist bind:value>` is a path, not a bind entry of an input: its
                            // type is the stored key's (any type with a codec), `lowerPersist` checks it.
                            // So is `<boink:query bind:value>`: a `Query` (F11).
                            const persist_bind = g.attrKind(at.*) == .bind and g.isPathBind(el);
                            if (!persist_bind) try g.checkHandlerValue(at, el);
                            if (g.attrKind(at.*) == .bind) {
                                const be = at.value.expr;
                                if (try g.asPath(g.src, be.toks)) |pp| try g.payWrite(pp.root, be.span.start);
                                try g.partWrite(try g.bindPlace(at), be.span.start, try g.print("`{s}`", .{at.name.text(g.src)}));
                                try g.note(g.exprCode(be), be.span.start);
                                // FM3: the holes of a form bind read its form (`aria-invalid`, the key).
                                if (g.opts.schema.form != null) if (try g.formBind(at, el)) |f|
                                    try g.note(try g.synthBuf(try g.formCall(f, "invalid")), be.span.start);
                            }
                            if (persist_bind) continue;
                            const before = g.scope.items.len;
                            try g.pushParam(at, "", true);
                            const body = try g.handlerBody(at, el);
                            if (g.needsCtx(at, &body)) {
                                if (g.pureComponent()) return g.fail(at.value.expr.span.start, "COMPONENT", "A handler with a `Ctx` (an effect statement) in a component: not yet, the handlers of a component are pure for now.", .{});
                            }
                            try g.noteBody(&body, at.value.expr.span.start);
                            g.scope.shrinkRetainingCapacity(before);
                        },
                        .static => try g.checkStatic(at),
                        else => {
                            g.group = try g.attrGroup(el, at);
                            defer g.group = &.{};
                            switch (at.value) {
                                .expr => |e| try g.note(g.exprCode(e), e.span.start),
                                .mixed => |parts| for (parts) |p| if (p == .expr) try g.note(g.exprCode(p.expr), p.expr.span.start),
                                else => {},
                            }
                        },
                    }
                }
                try g.analyse(el.kids);
            },
            .text, .snippet => {},
            .expr => |e| try g.note(g.exprCode(e), e.span.start),
            .if_ => |x| {
                var conds: std.ArrayList(Code) = .empty;
                for (x.arms) |arm| try conds.append(g.a, g.exprCode(arm.cond));
                for (x.arms) |arm| {
                    g.group = conds.items;
                    try g.note(g.exprCode(arm.cond), arm.cond.span.start);
                    g.group = &.{};
                    try g.analyse(arm.body);
                }
                if (x.else_) |el| try g.analyse(el);
            },
            .each => |*ea| {
                const id = try g.pushEach(ea);
                const kc = g.exprCode(ea.key.?);
                // The key and the filter are one hole.
                const kp: []const Code = if (g.eaches.items[id].keep) |pc| try g.a.dupe(Code, &.{ kc, pc }) else &.{kc};
                // The filter of a derived index list reads at the list: a write to its fields changes the list (not quiet).
                if (g.eaches.items[id].keep) |pc| {
                    g.group = kp;
                    defer g.group = &.{};
                    try g.note(pc, pc.start);
                    try g.keyFields(pc);
                }
                if (ea.else_) |el| try g.analyse(el);
                if (ea.select) |se| try g.note(g.exprCode(se), se.span.start);
                // The window field: a root write of it refreshes the window's keys (not `no list`).
                // In mode `host` nothing reads it.
                if (ea.window) |we| try g.note(g.exprCode(we), we.span.start);
                if (g.eaches.items[id].win) |wp| {
                    if (!inList(g.key_fields.items, wp.root.field)) try g.key_fields.append(g.a, wp.root.field);
                }
                // EL1: an each in an item reads its list there. An iterated source (IT1) is code:
                // its reads are noted where the each is.
                if (g.eaches.items[id].iter) |ic| try g.note(ic, ea.src.span.start) else try g.watchRead(g.eaches.items[id].src, ea.src.span.start);
                const before = try g.pushItemScope(id);
                {
                    // `model` in a key is not followed: MODEL IN AN ITEM.
                    g.group = kp;
                    g.model_calls = false;
                    defer {
                        g.group = &.{};
                        g.model_calls = true;
                    }
                    // EL1: the key is in the keys hole, not in an item: its reads are not in the
                    // each's own watch. A read that overlaps its list sets `key_list`.
                    const info = &g.eaches.items[id];
                    const n_watch = info.watch.items.len;
                    const had_all = info.watch_all;
                    try g.note(kc, kc.start);
                    const after = &g.eaches.items[id];
                    for (after.watch.items[n_watch..]) |w| if (try g.overlapsList(w, id)) {
                        after.key_list = true;
                    };
                    if (after.watch_all != null and had_all == null) after.key_list = true;
                    after.watch.shrinkRetainingCapacity(n_watch);
                    after.watch_pos.shrinkRetainingCapacity(n_watch);
                    after.watch_all = had_all;
                }
                try g.keyFields(kc);
                try g.analyse(ea.body);
                g.popItemScope(before);
            },
            .key => |k| {
                try g.note(g.exprCode(k.e), k.e.span.start);
                if (k.as_) |as_| {
                    try g.templateName(as_.text(g.src), as_.start, "key");
                    try g.scope.append(g.a, .{ .name = as_.text(g.src), .kind = .{ .const_ = .{ .code = g.exprCode(k.e), .scope_len = g.scope.items.len, .each_from = null } } });
                }
                try g.analyse(k.body);
                if (k.as_ != null) g.scope.shrinkRetainingCapacity(g.scope.items.len - 1);
            },
            .const_ => |c| {
                const name = c.name.text(g.src);
                try g.templateName(name, c.name.start, "constant");
                try g.note(g.exprCode(c.e), c.e.span.start);
                try g.scope.append(g.a, .{ .name = name, .kind = .{ .const_ = .{ .code = g.exprCode(c.e), .scope_len = g.scope.items.len, .each_from = g.each_stack.items.len } } });
            },
            .await_ => |*aw| try g.analyseAwait(aw),
            .match_ => |*m| try g.analyseMatch(m),
            .render => |r| switch (try g.renderKind(r)) {
                .snippet => |sn| {
                    // The arguments are one group: a hole of the body can read them together.
                    var args: std.ArrayList(Code) = .empty;
                    for (sn.args) |arg| try args.append(g.a, codeOf(g.src, arg, true));
                    g.group = args.items;
                    for (sn.args) |arg| try g.note(codeOf(g.src, arg, true), arg[0].start);
                    g.group = &.{};
                    const len0 = try g.pushSnippet(sn.snip, sn.args, r.e.span.start);
                    try g.snippetParams(sn.snip);
                    try g.analyse(sn.snip.body);
                    g.popSnippet(len0);
                },
                .raw => {},
                // The fallback is the component's own content.
                .slot => |sl| {
                    // The content reads the parent's state, which no set of the each names:
                    // the eaches around it watch all (`each_with`, JD1 5.2).
                    try g.watchRead(null, r.open);
                    // The arguments (C4): read here, as a prop is.
                    for (sl.args) |arg| try g.note(codeOf(g.src, arg, true), arg[0].start);
                    if (sl.fallback) |f| try g.analyse(f);
                },
            },
        };
    }

    /// `{#await}` (AW3): the task and the key read names here; each part's value is a
    /// template name in its body.
    fn analyseAwait(g: *Gen, aw: *const parse.Await) E!void {
        if (!g.opts.schema.awaits) return g.fail(aw.open, "AWAIT TARGET", "`{{#await}}` on the {s} schema: not yet; the html, dvui, macos, android and ios targets have it (docs/BOINK_TASK_WRITES.md 4.1).", .{g.opts.schema.name});
        g.fn_whole = true;
        try g.note(g.exprCode(aw.task), aw.task.span.start);
        g.fn_whole = false;
        if (aw.key) |k| try g.note(g.exprCode(k), k.span.start);
        try g.analyse(aw.pending);
        for ([_]?parse.AwaitPart{ aw.then_, aw.catch_ }) |op| if (op) |pt| {
            // The part's id, in the order `lowerAwait` gives it: an each over the value keeps it (AW6.4).
            const pid = g.an_parts;
            g.an_parts += 1;
            const before = g.scope.items.len;
            if (pt.name) |n| if (!std.mem.eql(u8, n.text(g.src), "_")) {
                try g.templateName(n.text(g.src), n.start, "value");
                try g.scope.append(g.a, .{ .name = n.text(g.src), .kind = .{ .part = pid } });
            };
            try g.analyse(pt.body);
            g.scope.shrinkRetainingCapacity(before);
        };
    }

    /// `{#match}` (JF5): the key hole reads `e` and the guards; the payload names of a case are
    /// constants in its body (`pushPayloads`).
    fn analyseMatch(g: *Gen, m: *const parse.Match) E!void {
        const mid = try g.pushMatch(m);
        const key = try g.matchKey(m);
        const one = [_]Code{key};
        g.group = &one;
        defer g.group = &.{};
        try g.note(g.exprCode(m.e), m.e.span.start);
        for (m.cases) |cs| {
            try g.checkBoinkNames(g.src, cs.pat.toks);
            const gd = cs.guard orelse continue;
            try g.checkBoinkNames(g.src, gd.toks);
            const binders = try lex.patternBinders(g.a, g.src, cs.pat.toks);
            const gc = g.exprCode(gd);
            const us = try g.uses(gc);
            for (us) |u| {
                if (useIn(binders, u.name)) continue;
                try g.checkUnbound(u.name, u.start, g.src, gd.toks, false);
                try g.noteUse(gc, us, u, u.start, g.scope.items.len, 0);
            }
        }
        try g.watchCode(key, m.open);
        g.group = &.{};
        for (m.cases, 0..) |*cs, ci| {
            const before = g.scope.items.len;
            try g.pushPayloads(mid, @intCast(ci), cs, m.e, true);
            try g.analyse(cs.body);
            g.scope.shrinkRetainingCapacity(before);
        }
    }

    fn useIn(us: []const lex.Use, name: []const u8) bool {
        for (us) |u| if (std.mem.eql(u8, u.name, name)) return true;
        return false;
    }

    /// The id of match `m`: the same in both passes, as `pushEach`.
    fn pushMatch(g: *Gen, m: *const parse.Match) E!u32 {
        const id = g.match_counter;
        g.match_counter += 1;
        if (id == g.matches.items.len) try g.matches.append(g.a, .{ .m = m, .ty = try g.matchType(m.e) });
        return id;
    }

    /// The payload names of case `ci` of match `mid`, each a constant whose code is its
    /// accessor call `boink_pay_M_C_name(C, e)`. `check`: the first pass checks the names.
    fn pushPayloads(g: *Gen, mid: u32, ci: u32, cs: *const parse.Case, e: parse.Expr, check: bool) E!void {
        const binders = try lex.patternBinders(g.a, g.src, cs.pat.toks);
        const scope_len = g.scope.items.len;
        // The place of the match value: a payload name directly in a tag is writable there.
        const ep: ?Place = if (try g.asPath(g.src, e.toks)) |pp| try g.place(pp.root, pp.path) else null;
        for (binders, 0..) |b, k| {
            // An or-pattern binds a name in each alternative: one constant.
            if (useIn(binders[0..k], b.name)) continue;
            if (check) try g.templateName(b.name, b.start, "payload name");
            const pid = for (g.pays.items, 0..) |p, j| {
                if (p.match == mid and p.case == ci and std.mem.eql(u8, p.name, b.name)) break j;
            } else blk: {
                const shape = try g.payShape(cs.pat.toks, b.start);
                var why = shape.why;
                if (why.len == 0) {
                    if (ep == null) why = "a `{#match}` whose value is not a model path" else if (ep.?.root == .model) why = "a `{#match}` on `model`" else if (g.placePart(ep.?) != null) why = "a `{#match}` on the value of an `{#await}` part";
                }
                try g.pays.append(g.a, .{ .match = mid, .case = ci, .name = b.name, .at = b.start, .place = ep, .writable = why.len == 0, .why = why, .tags = shape.tags });
                break :blk g.pays.items.len - 1;
            };
            const pat = try g.print("boink_pay_{d}_{d}_{s}({d}, {{e}})", .{ mid, ci, b.name, ci });
            const code = try g.spliceCode(pat, &.{.{ .key = "e", .code = g.exprCode(e) }});
            try g.scope.append(g.a, .{ .name = b.name, .kind = .{ .const_ = .{ .code = code, .scope_len = scope_len, .each_from = g.each_stack.items.len, .pay = @intCast(pid) } } });
        }
    }

    /// How the pattern `toks` binds the name at `start`: directly as a tag argument (nested
    /// tags too), with its label segments (`Loaded`, `1`), or the reason it is read-only.
    fn payShape(g: *Gen, toks: []const lex.Tok, start: u32) E!struct { tags: []const []const u8 = &.{}, why: []const u8 = "" } {
        const j = tokAt(toks, start) orelse return .{ .why = "a pattern boink cannot read" };
        for (toks, 0..) |t, k| if (t.kind == .pipe and depthAt(toks, k) == 0) return .{ .why = "an or-pattern" };
        if (j > 0 and isWord(g.src, toks[j - 1], "as")) return .{ .why = "an `as` name" };
        // The pattern without a top-level `as name`.
        var end = toks.len;
        for (toks, 0..) |t, k| if (depthAt(toks, k) == 0 and isWord(g.src, t, "as")) {
            end = k;
            break;
        };
        var tags: std.ArrayList([]const u8) = .empty;
        var lo = j;
        var hi = j + 1;
        while (true) {
            if (lo == 0 and hi == end) break;
            const o = openBefore(toks, lo) orelse return .{ .why = "a name that is not a tag argument" };
            const whole = (toks[lo - 1].kind == .lparen or toks[lo - 1].kind == .comma) and (toks[hi].kind == .rparen or toks[hi].kind == .comma);
            switch (toks[o].kind) {
                .lbrace => return .{ .why = "a record pattern" },
                .lbrack => return .{ .why = "a list pattern" },
                else => {},
            }
            if (!whole or o == 0 or toks[o - 1].kind != .upper) return .{ .why = "a name that is not a tag argument" };
            var idx: u32 = 0;
            var d: usize = 0;
            for (toks[o + 1 .. lo]) |t| switch (t.kind) {
                .lparen, .lbrack, .lbrace => d += 1,
                .rparen, .rbrack, .rbrace => d -= 1,
                .comma => if (d == 0) {
                    idx += 1;
                },
                else => {},
            };
            try tags.insert(g.a, 0, try g.print("{d}", .{idx}));
            try tags.insert(g.a, 0, g.src[toks[o - 1].start..toks[o - 1].end]);
            lo = o - 1;
            hi = (lex.matching(toks, o) orelse return .{ .why = "a pattern boink cannot read" }) + 1;
        }
        if (tags.items.len == 0) return .{ .why = "a name that is not a tag argument" };
        return .{ .tags = tags.items };
    }

    /// The bracket that holds token `lo`, or null at the top level.
    fn openBefore(toks: []const lex.Tok, lo: usize) ?usize {
        var d: usize = 0;
        var k = lo;
        while (k > 0) {
            k -= 1;
            switch (toks[k].kind) {
                .rparen, .rbrack, .rbrace => d += 1,
                .lparen, .lbrack, .lbrace => if (d == 0) return k else {
                    d -= 1;
                },
                else => {},
            }
        }
        return null;
    }

    /// The bracket depth of token `k` in `toks`.
    fn depthAt(toks: []const lex.Tok, k: usize) usize {
        var d: usize = 0;
        for (toks[0..k]) |t| switch (t.kind) {
            .lparen, .lbrack, .lbrace => d += 1,
            .rparen, .rbrack, .rbrace => d -|= 1,
            else => {},
        };
        return d;
    }

    /// The updater's pattern and new value for the payload name `name` of case `cs`: each
    /// tag on the way to it is rebuilt, a number or a bare tag argument kept, any other
    /// argument named `boink_wN`; the name becomes `boink_f(name)`.
    fn updaterArm(g: *Gen, cs: parse.Case, at: u32, name: []const u8) E!struct { pat: Buf, expr: Buf } {
        const toks = cs.pat.toks;
        const j = tokAt(toks, at).?;
        var end = toks.len;
        for (toks, 0..) |t, k| if (depthAt(toks, k) == 0 and isWord(g.src, t, "as")) {
            end = k;
            break;
        };
        var pat: Buf = .{};
        var expr: Buf = .{};
        var n: u32 = 0;
        try g.updaterArg(toks, 0, end, j, name, &pat, &expr, &n);
        return .{ .pat = pat, .expr = expr };
    }

    fn updaterArg(g: *Gen, toks: []const lex.Tok, lo: usize, hi: usize, j: usize, name: []const u8, pat: *Buf, expr: *Buf, n: *u32) E!void {
        if (lo == j and hi == j + 1) {
            try pat.s(g.a, name);
            try expr.f(g.a, "boink_f({s})", .{name});
            return;
        }
        const tag = g.src[toks[lo].start..toks[lo].end];
        try pat.f(g.a, "{s}(", .{tag});
        try expr.f(g.a, "{s}(", .{tag});
        var a = lo + 2;
        var d: usize = 0;
        var k = lo + 2;
        var first = true;
        while (k < hi) : (k += 1) {
            const t = toks[k];
            const last = k + 1 == hi;
            switch (t.kind) {
                .lparen, .lbrack, .lbrace => d += 1,
                .rparen, .rbrack, .rbrace => if (d > 0) {
                    d -= 1;
                },
                else => {},
            }
            if (!((t.kind == .comma and d == 0) or last)) continue;
            const b = k;
            if (!first) {
                try pat.s(g.a, ", ");
                try expr.s(g.a, ", ");
            }
            first = false;
            if (a <= j and j < b) {
                try g.updaterArg(toks, a, b, j, name, pat, expr, n);
            } else if (b - a == 1 and (toks[a].kind == .num or toks[a].kind == .upper)) {
                const txt = g.src[toks[a].start..toks[a].end];
                try pat.s(g.a, txt);
                try expr.s(g.a, txt);
            } else {
                try pat.f(g.a, "boink_w{d}", .{n.*});
                try expr.f(g.a, "boink_w{d}", .{n.*});
                n.* += 1;
            }
            a = k + 1;
        }
        try pat.s(g.a, ")");
        try expr.s(g.a, ")");
    }

    /// A write of the template name `name` at `pos`: an error when it is a read-only payload name.
    fn payWrite(g: *Gen, name: []const u8, pos: u32) E!void {
        const b = g.resolve(name) orelse return;
        if (b != .const_) return;
        if (b.const_.pat) |eid| return g.eachWrite(eid, pos, null, name);
        const p = b.const_.pay orelse return;
        const pi = g.pays.items[p];
        if (pi.writable) return;
        return g.fail(pos, "MATCH WRITE", "`{s}` is a payload name of {s}: it is read-only. A write needs a name bound directly as a tag argument of a `{{#match}}` on a model path, as `words` in `{{:case Loaded(title, words)}}`.", .{ name, pi.why });
    }

    /// Each `id` lists a payload of a `{#match}` case (directly, or as an item of one).
    fn eachPay(g: *const Gen, id: u32) bool {
        var r = g.eaches.items[id].src;
        while (true) switch (r.root) {
            .payload => return true,
            .item => |k| r = g.eaches.items[k].src,
            else => return false,
        };
    }

    /// The pattern of `cs` with each binder that `keep` does not name turned into `_`
    /// (`{ x }` into `{ x: _ }`, `as x` into `as _x`), copied with its map.
    fn patternWith(g: *Gen, b: *Buf, pat: parse.Expr, keep: []const lex.Use) E!void {
        const toks = pat.toks;
        var last = pat.span.start;
        for (toks, 0..) |t, j| {
            if (t.kind != .lower) continue;
            const name = g.src[t.start..t.end];
            if (lex.isKeyword(name) or name[0] == '_') continue;
            if (j > 0 and toks[j - 1].kind == .dot) continue;
            if (j + 1 < toks.len and toks[j + 1].kind == .colon) continue;
            if (useIn(keep, name)) continue;
            try b.copy(g.a, g.src, last, t.start, true);
            const after_as = j > 0 and isWord(g.src, toks[j - 1], "as");
            if (after_as) {
                try b.f(g.a, "_{s}", .{name});
            } else if (inRecord(toks, j)) {
                try b.f(g.a, "{s}: _", .{name});
            } else try b.s(g.a, "_");
            last = t.end;
        }
        try b.copy(g.a, g.src, last, pat.span.end, true);
    }

    /// Token `j` is a field name alone in a record pattern (`{ x, y }`).
    fn inRecord(toks: []const lex.Tok, j: usize) bool {
        var depth: usize = 0;
        var k = j;
        while (k > 0) {
            k -= 1;
            switch (toks[k].kind) {
                .rparen, .rbrack, .rbrace => depth += 1,
                .lparen, .lbrack => if (depth == 0) return false else {
                    depth -= 1;
                },
                .lbrace => if (depth == 0) return true else {
                    depth -= 1;
                },
                else => {},
            }
        }
        return false;
    }

    /// The key hole of match `m` (design D): `match e { Pat => "0" ... }`, `e` and the patterns
    /// copied with their map, a binder that no guard reads turned into `_`. When the type of
    /// `e` is known, a local with that annotation: Roc then reports a missing case once, at
    /// the match. The `match` keyword maps to the one of `{#match`.
    fn matchKey(g: *Gen, m: *const parse.Match) E!Code {
        var b: Buf = .{};
        const ty = g.matches.items[g.match_counter - 1].ty;
        if (ty) |t| {
            try b.f(g.a, "{{\n\tboink_s : {s}\n\tboink_s = ", .{t});
            try b.copy(g.a, g.src, m.e.span.start, m.e.span.end, true);
            try b.s(g.a, "\n\t");
        }
        try b.copy(g.a, g.src, m.open + 2, m.open + 7, true);
        if (ty != null) try b.s(g.a, " boink_s {\n") else {
            try b.s(g.a, " ");
            try b.copy(g.a, g.src, m.e.span.start, m.e.span.end, true);
            try b.s(g.a, " {\n");
        }
        const tab = if (ty != null) "\t\t" else "\t";
        for (m.cases, 0..) |cs, ci| {
            try b.s(g.a, tab);
            const keep: []const lex.Use = if (cs.guard) |gd| try g.uses(g.exprCode(gd)) else &.{};
            try g.patternWith(&b, cs.pat, keep);
            if (cs.guard) |gd| {
                try b.s(g.a, " if ");
                try b.copy(g.a, g.src, gd.span.start, gd.span.end, true);
            }
            try b.f(g.a, " => \"{d}\"\n", .{ci});
        }
        try b.s(g.a, if (ty != null) "\t}\n}" else "}");
        var c = try g.synth(b.text.items);
        c.runs = b.runs.items;
        return c;
    }

    /// The declared type text of `e` when it is a path whose type boink knows (`useType`).
    fn matchType(g: *Gen, e: parse.Expr) E!?[]const u8 {
        const pp = try g.asPath(g.src, e.toks) orelse return null;
        const b = g.resolve(pp.root) orelse return null;
        return g.useType(.{ .bind = b }, pp.path);
    }

    /// The part ids from the outermost part around part `p` to `p` (AW3): the values its
    /// tables and its view function take.
    fn partChain(g: *Gen, p: ?u32) E![]const u32 {
        var out: std.ArrayList(u32) = .empty;
        var q = p;
        while (q) |x| : (q = g.parts.items[x].outer) try out.insert(g.a, 0, x);
        return out.items;
    }

    /// `boink_v0, boink_v2`: the values of the parts of `chain`, as arguments.
    fn partArgs(g: *Gen, chain: []const u32) E![]const u8 {
        var o: std.ArrayList(u8) = .empty;
        for (chain, 0..) |x, i| try o.print(g.a, "{s}boink_v{d}", .{ if (i > 0) ", " else "", x });
        return o.items;
    }

    /// The same as parameters: `_boink_v0` for a value the code `text` does not use.
    fn partParams(g: *Gen, chain: []const u32, text: []const u8) E![]const u8 {
        var o: std.ArrayList(u8) = .empty;
        for (chain, 0..) |x, i| {
            const name = try g.print("boink_v{d}", .{x});
            try o.print(g.a, "{s}{s}{s}", .{ if (i > 0) ", " else "", if (usesWord(text, name)) "" else "_", name });
        }
        return o.items;
    }

    /// `{#await}` (AW3): the key hole, the task function, the parts, then op 17 on the
    /// pending part.
    fn lowerAwait(g: *Gen, aw: *const parse.Await, pre: bool) E!VNode {
        const tc = g.exprCode(aw.task);
        g.fn_whole = true;
        const bs = try g.bindings(&.{tc}, null);
        g.fn_whole = false;
        // A task binds what it reads at its start (decision D3): the start gets the model and
        // the env of the host's call, so a task may read an item, its index or `selected`
        // (AW6.2), also in a `{:then}` or `{:catch}` part (AW9.2), and in the view lowering
        // (DVUI, AW9.3: the await's scope is its key's read set, the item paths it reads).
        // A prop (only in a component, AW6.3) is a function of the model, the env and the depth,
        // so the task binds it at its start too. A handler's names (only in a handler) are not
        // in scope here: `AWAIT TASK` is a guard.
        var item = false;
        for (try g.flatBound(bs)) |b| switch (b.kind) {
            .field, .model, .part, .const_, .arg, .module_item => {},
            // A path argument has a place (`pushSnippet`).
            .alias => |al| if ((try g.placeIn(al.root, al.path, al.scope_len)).?.root == .item) {
                item = true;
            },
            .item, .index, .selected => item = true,
            .prop => {},
            .event, .ctx, .barrier => return g.awaitTaskFail(tc, b.name, "a name of a handler"),
        };
        // The task function: its prelude reads the model at the start.
        g.table = .helper;
        g.resetHelper();
        const task_lines = try g.prelude(bs, "boink_m");
        // The key hole: `key=`, or the values of the model names the task reads.
        var key: u32 = undefined;
        var key_deps: u64 = 0;
        if (aw.key) |ke| {
            key = try g.simpleHole(ke.span.start, "{#await} key=", "boink_str", ke);
        } else {
            g.table = .texts;
            var keep: std.ArrayList(Bound) = .empty;
            // The key's values: each model name, and each item path the task reads (AW6.2:
            // `row.q`, not the whole item, so a write of another field of the item, as its
            // label `rows[].n`, gives the same key and starts no task); an index and
            // `selected` by name. The key's read set is the item paths alone (`rows.q`, AW13),
            // and it is the await's scope too (AW9.3, SD1), so a write of `rows[].n` does not
            // call the key hole. Each prop it reads too (AW6.3, in a component: `Str.inspect((q, label))`).
            var vals: std.ArrayList([]const u8) = .empty;
            for (try g.flatBound(bs)) |b| switch (b.kind) {
                .field, .model, .prop => {
                    try keep.append(g.a, .{ .name = b.name, .kind = b.kind });
                    try vals.append(g.a, b.name);
                },
                // A path argument of a snippet: the paths read under it, wherever its place is
                // (AK1: before, only a path into an item was in the key).
                .item, .index, .selected, .alias => if (item or b.kind == .alias) {
                    var kb: Bound = .{ .name = b.name, .kind = b.kind };
                    try kb.paths.appendSlice(g.a, b.paths.items);
                    try keep.append(g.a, kb);
                    const paths = if (b.kind == .item or b.kind == .alias) b.paths.items else &[_][]const []const u8{&.{}};
                    if (paths.len == 0) try vals.append(g.a, b.name);
                    for (paths) |q| {
                        const v = try g.joinPath(b.name, q);
                        if (!inList(vals.items, v)) try vals.append(g.a, v);
                    }
                },
                else => {},
            };
            var r: Buf = .{};
            if (vals.items.len == 0) {
                try r.s(g.a, "\"\"");
            } else {
                try r.s(g.a, "Str.inspect(");
                if (vals.items.len > 1) try r.s(g.a, "(");
                for (vals.items, 0..) |v, i| try r.f(g.a, "{s}{s}", .{ if (i > 0) ", " else "", v });
                if (vals.items.len > 1) try r.s(g.a, ")");
                try r.s(g.a, ")");
            }
            const lines = try g.prelude(keep.items, "boink_m");
            g.next_deps = try g.readSet(keep.items);
            key = try g.addArm(&g.texts, true, aw.task.span.start, if (item) "{#await} key (the model names and item paths the task reads)" else "{#await} key (the model names the task reads)", lines, r);
        }
        key_deps = g.texts.items[key].deps;
        const id: u32 = @intCast(g.awaits.items.len);
        try g.awaits.append(g.a, .{ .pos = aw.open, .key = key, .explicit_key = aw.key != null, .task_lines = task_lines, .task = tc, .outer = g.cur_part, .key_deps = key_deps, .item = item });
        const pending = try g.a.create(VNode);
        pending.* = try g.single(try g.lower(aw.pending, pre), aw.open, "the pending part of an `{#await}`");
        g.awaits.items[id].pending = pending;
        for ([_]?parse.AwaitPart{ aw.then_, aw.catch_ }, 0..) |op, k| if (op) |pt| {
            const pid: u32 = @intCast(g.parts.items.len);
            try g.parts.append(g.a, .{ .await_ = id, .then_ = k == 0, .pos = pt.at, .outer = g.cur_part, .each_base = @intCast(g.each_stack.items.len) });
            if (k == 0) g.awaits.items[id].then_ = pid else g.awaits.items[id].catch_ = pid;
            const before = g.scope.items.len;
            if (pt.name) |n| if (!std.mem.eql(u8, n.text(g.src), "_"))
                try g.scope.append(g.a, .{ .name = n.text(g.src), .kind = .{ .part = pid } });
            const saved = g.cur_part;
            g.cur_part = pid;
            const tree = try g.single(try g.lower(pt.body, pre), pt.at, if (k == 0) "a `{:then}` part" else "a `{:catch}` part");
            g.cur_part = saved;
            g.scope.shrinkRetainingCapacity(before);
            g.parts.items[pid].tree = tree;
        };
        return .{ .await_ = .{ .id = id, .pending = pending } };
    }

    /// `bs` with the names of its constants' blocks, under names of their own (`boink_k1`).
    fn flatBound(g: *Gen, bs: []const Bound) E![]const Bound {
        var out: std.ArrayList(Bound) = .empty;
        try out.appendSlice(g.a, bs);
        var i: usize = 0;
        while (i < out.items.len) : (i += 1) if (out.items[i].own) |own| for (own) |b| {
            var x = b;
            x.name = try g.print("boink_k{d}", .{out.items.len});
            try out.append(g.a, x);
        };
        return out.items;
    }

    /// `AWAIT TASK`: a guard. Since AW9.3 no template reaches it (see `lowerAwait`); since AW6.3
    /// a prop compiles.
    fn awaitTaskFail(g: *Gen, tc: Code, name: []const u8, what: []const u8) E {
        var pos = tc.start;
        for (try g.uses(tc)) |u| if (std.mem.eql(u8, u.name, name)) {
            pos = usePos(tc, u, tc.start);
            break;
        };
        return g.fail(pos, "AWAIT TASK", "The task of `{{#await}}` reads `{s}`, {s}: the task reads the model when it starts, where no event is known. Read model fields, props, `{{@const}}` names of them, or the value of a `{{:then}}` part around it.", .{ name, what });
    }

    // ---- static directives (docs/BOINK_SCHEMA.md 2.3, 2.4) ----

    /// `in:css={v}`: an arg, and no value or a constant in braces. The L3 call gives a
    /// `Static`, so the value must be known when the op list is built: it reads no name
    /// of the template (O4); names of the `<script>` and literals are fine.
    fn checkStatic(g: *Gen, at: *const parse.Attr) E!void {
        const dn = at.name.text(g.src);
        if (at.arg.text(g.src).len == 0) return g.fail(at.name.start, "DIRECTIVE", "`{s}` needs a kind: `{s}:name`.", .{ dn, at.prefix });
        const what = g.src[at.name.start..at.arg.end];
        const d = g.opts.schema.directive(at.prefix).?;
        if (g.opts.schema.refusedOf(at.prefix, at.arg.text(g.src))) |r| {
            const from = resolveArg(d, at.arg.text(g.src), g.arg_names).from;
            if (std.mem.eql(u8, from, d.module) or std.mem.eql(u8, from, "schema"))
                return g.fail(at.arg.start, "REFUSED KIND", "`{s}`: the {s} target refuses `{s}`: {s}", .{ what, g.opts.schema.name, at.arg.text(g.src), r.doc });
        }
        switch (at.value) {
            .none => {},
            .expr => |e| {
                const c = g.exprCode(e);
                for (try g.uses(c)) |u| {
                    if (g.resolve(u.name) != null) return g.fail(u.start, "DIRECTIVE", "`{s}` takes a constant; it cannot read `{s}`, a name of the template. Use a literal or a name of the `<script>`.", .{ what, u.name });
                    try g.checkUnbound(u.name, u.start, c.buf, c.toks, false);
                }
            },
            else => return g.fail(at.name.start, "DIRECTIVE", "`{s}` takes its options in braces: `{s}={{{{ ... }}}}`.", .{ dn, dn }),
        }
    }

    /// The Roc call of a static directive, `Anim.intro(Anim.css({}).global())`: the
    /// schema entry's `call`, the arg as `resolveArg` finds it (a `<script>` name, an import,
    /// a qualified name, else the entry's `arg` pattern), the value (or `{}`), and the method
    /// of each modifier. The value is mapped; the arg pattern (`Anim.css`)
    /// has one map entry at the arg, so roc's "`Anim.fdae` does not exist" points there.
    fn staticCall(g: *Gen, at: *const parse.Attr) E!Buf {
        const d = g.opts.schema.directive(at.prefix).?;
        if (d.module.len > 0) try g.addImport(try g.print("import {s}", .{d.module}));
        const r = resolveArg(d, at.arg.text(g.src), g.arg_names);
        var b: Buf = .{};
        try b.f(g.a, "{s}(", .{d.call});
        try b.runs.append(g.a, .{ .at = @intCast(b.text.items.len), .src = at.arg.start, .len = at.arg.end - at.arg.start });
        try b.f(g.a, "{s}{s}{s}(", .{ r.pre, at.arg.text(g.src), r.post });
        switch (at.value) {
            .expr => |e| try b.copy(g.a, g.src, e.span.start, e.span.end, true),
            else => try b.s(g.a, "{}"),
        }
        try b.s(g.a, ")");
        for (at.mods) |m| {
            const x = d.mod(m.text(g.src)).?;
            if (x.method.len > 0) try b.f(g.a, ".{s}()", .{x.method});
        }
        try b.s(g.a, ")");
        return b;
    }

    // ---- components (use site) ----

    fn isComponentTag(tag: []const u8) bool {
        return scopem.isComponentTag(tag);
    }

    /// A `bind:x={path}` of a component use (CB1): the bindable prop `x`, its place, the attribute.
    const CompBind = struct { name: []const u8, place: Place, at: *const parse.Attr };

    /// The `bind:` attributes of the component use `el`, each with its place (`bindPlace`).
    fn componentBinds(g: *Gen, el: *const parse.Element) E![]const CompBind {
        var out: std.ArrayList(CompBind) = .empty;
        for (el.attrs) |*at| if (g.attrKind(at.*) == .bind) try out.append(g.a, .{ .name = at.arg.text(g.src), .place = try g.bindPlace(at), .at = at });
        return out.items;
    }

    /// The places of the binds of a use (C4c: the read set of its slot arguments).
    fn placesOf(g: *Gen, binds: []const CompBind) E![]const Place {
        const out = try g.a.alloc(Place, binds.len);
        for (binds, out) |b, *o| o.* = b.place;
        return out;
    }

    /// The place that `bind:x={path}` reads and writes, on a primitive or a component: a model
    /// field or an item, with fields after it. Error BIND at the path: not a path, or not a place.
    fn bindPlace(g: *Gen, at: *const parse.Attr) E!Place {
        const e = at.value.expr;
        const bad = "`{s}` takes a path: a model field or an item, with fields after it (`row.c`).";
        const pp = try g.asPath(g.src, e.toks) orelse return g.fail(e.span.start, "BIND", bad, .{at.name.text(g.src)});
        const pl = try g.place(pp.root, pp.path) orelse return g.fail(e.span.start, "BIND", bad, .{at.name.text(g.src)});
        if (pl.root == .model) return g.fail(e.span.start, "BIND", bad, .{at.name.text(g.src)});
        return pl;
    }

    fn analyseComponent(g: *Gen, el: *const parse.Element) E!void {
        // The content a use gives for the slots (JF7), and the slots it leaves out (SR1): checked
        // against the component's slot table.
        {
            const tag = el.tag.text(g.src);
            if (g.opts.comps) |cs| if (try cs.slotsOf(g.a, tag)) |slots| {
                const found = try scopem.checkSlots(g.a, g.src, el, tag, slots);
                if (found.len > 0) return g.fail(found[0].start, found[0].title, "{s}", .{found[0].message});
            };
        }
        if (hasContent(g.src, el)) {
            const tag = el.tag.text(g.src);
            // The content is in the scope of this template, at the use.
            const slots = try g.slotsOf(tag);
            const use = try g.useReads(el);
            {
                const cs = try g.enterContent(slots, scopem.default_slot, null, use);
                try g.analyse(el.kids);
                g.exitContent(cs);
            }
            for (el.kids) |*k| if (k.* == .snippet) {
                const cs = try g.enterContent(slots, k.snippet.name.text(g.src), &k.snippet, use);
                try g.analyse(k.snippet.body);
                g.exitContent(cs);
            };
        }
        for (el.attrs) |*at| switch (g.attrKind(at.*)) {
            .plain => switch (at.value) {
                .expr => |e| try g.note(g.exprCode(e), e.span.start),
                .mixed => return g.fail(at.name.start, "COMPONENT", "A prop is `name=\"text\"` or `name={{expr}}`.", .{}),
                else => {},
            },
            .bind => {
                const what = at.name.text(g.src);
                if (at.mods.len > 0 or at.value != .expr) return g.fail(at.name.start, "COMPONENT", "`{s}` on a component takes a path in braces: `bind:{s}={{path}}`.", .{ what, at.arg.text(g.src) });
                const e = at.value.expr;
                const pl = try g.bindPlace(at);
                const pp = (try g.asPath(g.src, e.toks)).?;
                try g.noteName(pp.root, e.span.start, g.scope.items.len, 0);
                // EL1: its holes read the place, and its handlers write it.
                try g.watchRead(pl, e.span.start);
                try g.partWrite(pl, e.span.start, try g.print("`{s}`", .{what}));
            },
            else => return g.fail(at.name.start, "COMPONENT", "`{s}` on a component: a component takes `bind:name={{path}}` and props (`name=\"text\"`, `name={{expr}}`).", .{at.name.text(g.src)}),
        };
    }

    /// The field of the root model or the bindable prop at the root of place `p` (through the
    /// lists of its items), or null: a part value.
    fn rootField(g: *const Gen, p: Place) ?[]const u8 {
        return switch (p.root) {
            .field => |f| f,
            .item => |k| g.rootField(g.eaches.items[k].src),
            .payload => |k| if (g.pays.items[k].place) |pl| g.rootField(pl) else null,
            .model, .part, .arg, .iter => null,
        };
    }

    /// A use with content: nodes between its tags other than white space (JF7).
    fn hasContent(src: []const u8, el: *const parse.Element) bool {
        for (el.kids) |k| if (!(k == .text and isWs(k.text.text(src)))) return true;
        return false;
    }

    /// `Child.view(step, { x: boink_bind_N_x, label: boink_prop_N_label })` and the helpers it
    /// needs (CB1): a `Scope` record `{ get, over, modes }` for each `bind:x={p}`, a function for
    /// each value prop; `step` is the env entries above the use.
    fn lowerComponent(g: *Gen, el: *const parse.Element) E!VNode {
        const tag = el.tag.text(g.src);
        if (!inList(g.comp_tags.items, tag)) try g.comp_tags.append(g.a, tag);
        const n = g.comp_counter;
        g.comp_counter += 1;
        try g.addImport(try g.print("import {s}", .{tag}));
        const binds = try g.componentBinds(el);
        const depth: u32 = @intCast(g.each_stack.items.len);
        const step = if (g.component) (if (depth == 0) "boink_step" else try g.print("boink_step + {d}", .{depth})) else try g.print("{d}", .{depth});
        // A helper of a component takes `step, props` (BG2: `_step` or `_props` when its
        // value does not read it).
        const args = if (g.component) "(boink_step, boink_props)" else "";
        // The call maps to the tag: roc reports a type error of a use (a bind whose place has
        // another type than the bindable prop, a prop of the wrong type) at the call, so it
        // shows at `<Child` in the .boink.
        var ccall: Buf = .{};
        try ccall.runs.append(g.a, .{ .at = 0, .src = el.tag.start, .len = @intCast(tag.len) });
        try ccall.f(g.a, "{s}.view({s}, ", .{ tag, step });
        // roc reports a mismatch of a bind at the whole props record: it maps to the tag.
        try ccall.runs.append(g.a, .{ .at = @intCast(ccall.text.items.len), .src = el.tag.start, .len = 1 });
        try ccall.s(g.a, "{");
        // Its labels (W3): the places of its binds (its handlers write only through them),
        // the lists around it, and what its props read (its holes may show them).
        var reads: u64 = try g.enclosingBits(&.{});
        var first = true;
        for (binds) |b| {
            // The modes a handler of the component could have at the use site (5.6): in an
            // item, only the `up` bit (an item write is mode 0 or 1); at the root, no quiet bit
            // (only a `select`'s, mode 3, since W7) when the place holds a list an each shows
            // or a key reads. In a component, also those of the bind its place is in.
            var modes: u8 = 7;
            if (depth > 0) {
                modes = 1;
            } else switch (b.place.root) {
                .field => |fname| if (inList(g.source_fields.items, fname) or inList(g.key_fields.items, fname)) {
                    modes = 5;
                },
                .model, .payload => modes = 5,
                .item, .part, .arg, .iter => modes = 1,
            }
            var t: Buf = .{};
            g.table = .helper;
            g.resetHelper();
            const body = try g.readPlace(b.place, "boink_m");
            const envs = g.envParams(@backingInt(Table.helper));
            try t.f(g.a, "{{ get: |boink_m, {s}| {s}, over: ", .{ envs, body });
            g.resetHelper();
            const wbody = try g.overPlace("boink_m", b.place);
            const envs2 = g.envParams(@backingInt(Table.helper));
            try t.f(g.a, "|boink_m, {s}, boink_f| {s}, modes: ", .{ envs2, wbody });
            const outer = if (g.component) g.rootField(b.place) else null;
            if (outer) |f| {
                if (modes == 7) try t.f(g.a, "boink_props.{s}.modes", .{f}) else try t.f(g.a, "boink_props.{s}.modes.bitwise_and({d})", .{ f, modes });
            } else try t.f(g.a, "{d}.U8", .{modes});
            try t.s(g.a, " }");
            var bt: Buf = .{};
            try bt.f(g.a, "boink_bind_{d}_{s} = ", .{ n, b.name });
            if (g.component) try bt.f(g.a, "|{s}boink_step, {s}boink_props| ", .{ if (usesWord(t.text.items, "boink_step")) "" else "_", if (usesWord(t.text.items, "boink_props")) "" else "_" });
            try bt.buf(g.a, t);
            try g.helpers.append(g.a, .{ .comment = try g.print("# {s} <{s}> bind:{s}", .{ try g.locStr(b.at.name.start), tag, b.name }), .text = bt });
            // The field maps to the bind's name (as `staticCall`'s argument).
            try ccall.s(g.a, if (first) " " else ", ");
            try ccall.runs.append(g.a, .{ .at = @intCast(ccall.text.items.len), .src = b.at.arg.start, .len = b.at.arg.end - b.at.arg.start });
            try ccall.f(g.a, "{s}: boink_bind_{d}_{s}{s}", .{ b.name, n, b.name, args });
            first = false;
            reads |= try g.placeBits(b.place);
        }
        var prop_bs: std.ArrayList([]const Bound) = .empty;
        for (el.attrs) |at| {
            if (g.attrKind(at) != .plain) continue;
            const name = at.name.text(g.src);
            var pv: Buf = .{};
            switch (at.value) {
                .none => try pv.s(g.a, "|_, _, _| Bool.True"),
                .text => |tx| try pv.f(g.a, "|_, _, _| {s}", .{try g.strLit(try decode(g.a, tx.text(g.src)))}),
                .expr => |e| {
                    g.table = .helper;
                    g.resetHelper();
                    const c = g.exprCode(e);
                    const pbs = try g.bindings(&.{c}, null);
                    reads |= try g.boundBits(pbs);
                    try prop_bs.append(g.a, pbs);
                    const lines = try g.prelude(pbs, "boink_m");
                    const k = @backingInt(Table.helper);
                    const used_m = lines.len > 0;
                    try pv.f(g.a, "|{s}, {s}| ", .{ if (used_m) "boink_m" else "_boink_m", g.envParams(k) });
                    var blk: Block = .{};
                    try blk.lines.appendSlice(g.a, lines);
                    blk.result = try g.codeBuf(c);
                    try pv.buf(g.a, try g.asExpr(blk));
                },
                .mixed => unreachable,
            }
            var pt: Buf = .{};
            try pt.f(g.a, "boink_prop_{d}_{s} = ", .{ n, name });
            const is_expr = at.value == .expr;
            if (g.component) try pt.f(g.a, "|{s}boink_step, {s}boink_props| ", .{ if (is_expr and usesWord(pv.text.items, "boink_step")) "" else "_", if (is_expr and usesWord(pv.text.items, "boink_props")) "" else "_" });
            try pt.buf(g.a, pv);
            try g.helpers.append(g.a, .{ .comment = try g.print("# {s} <{s}> {s}", .{ try g.locStr(at.name.start), tag, name }), .text = pt });
            try ccall.f(g.a, "{s} {s}: boink_prop_{d}_{s}{s}", .{ if (first) "" else ",", name, n, name, args });
            first = false;
        }
        try ccall.s(g.a, if (first) "})" else " })");
        // The op list: the same arguments, then the Ctx maker, the stubs and the settle of the
        // template's `ops` (AW6.3a: every component's `ops` takes it).
        var ops: Buf = .{};
        try ops.runs.append(g.a, .{ .at = 0, .src = el.tag.start, .len = @intCast(tag.len) });
        try ops.f(g.a, "{s}.ops{s}", .{ tag, ccall.text.items[tag.len + ".view".len ..] });
        // The same runs in the op list's call, shifted by `.ops` in place of `.view`.
        for (ccall.runs.items[1..]) |r| try ops.runs.append(g.a, .{ .at = r.at - 1, .src = r.src, .len = r.len });
        ops.text.items.len -= 1;
        const give = try g.lowerContent(el, tag, .{ .binds = try g.placesOf(binds), .props = prop_bs.items });
        if (give == null) try ops.s(g.a, ", boink_cx, boink_st, boink_settle!)") else ccall.text.items.len -= 1;
        const cdeps: u64 = if (g.component or binds.len == 0) ALL_FIELDS else reads;
        try g.ex_scopes.append(g.a, .{ .pos = el.open, .what = try g.print("<{s}>", .{tag}), .deps = cdeps });
        // The write base of the use (AW14 D2, named CB1): a KEYED with the base mark around
        // the view (an op 7 with `n` 0 before op 100 in the op list).
        // A use with content in a component (C3): the base has the module's name, so it keeps
        // a frame that the content's slot mark finds (`\u(2)names\u(0)Owner`; no names for
        // a use with no bind: the base around it).
        const wbase = if (give != null and g.component) try g.print("{s}\\u(0){s}", .{ (try g.compBase(binds)) orelse "", g.opts.module }) else try g.compBase(binds);
        if (wbase) |wb| if (give == null) {
            var w: Buf = .{};
            try w.f(g.a, "Keyed(\"\\u(2){s}\", ", .{wb});
            try w.buf(g.a, ccall);
            try w.s(g.a, ")");
            ccall = w;
        };
        return .{ .comp = .{ .view = ccall, .ops = ops, .labels = try g.labelsOf(cdeps), .base = wbase, .give = give } };
    }

    /// A render of a dynamic slot (C4): a closure of the model, the env and the depth for each
    /// argument, as a prop is (`boink_arg_<site>_<k>`), and the depth there.
    fn slotSite(g: *Gen, idx: u32, args: []const []const lex.Tok, pos: u32) E!u32 {
        const site: u32 = @intCast(g.slot_sites.items.len);
        const saved = g.table;
        defer g.table = saved;
        var refs: std.ArrayList([]const u8) = .empty;
        for (args, 0..) |arg, k| {
            g.table = .helper;
            g.resetHelper();
            const c = codeOf(g.src, arg, true);
            const pbs = try g.bindings(&.{c}, null);
            const lines = try g.prelude(pbs, "boink_m");
            const kt = @backingInt(Table.helper);
            var blk: Block = .{};
            try blk.lines.appendSlice(g.a, lines);
            blk.result = try g.codeBuf(c);
            const body = try g.asExpr(blk);
            var pv: Buf = .{};
            // An index argument reads the env only: its accessor takes `_boink_m`.
            try pv.f(g.a, "|{s}, {s}| ", .{ if (usesWord(body.text.items, "boink_m")) "boink_m" else "_boink_m", g.envParams(kt) });
            try pv.buf(g.a, body);
            const cn = g.uses_cn[kt];
            var pt: Buf = .{};
            try pt.f(g.a, "boink_arg_{d}_{d} = |{s}boink_step, {s}boink_props{s}| ", .{ site, k, if (usesWord(pv.text.items, "boink_step")) "" else "_", if (usesWord(pv.text.items, "boink_props")) "" else "_", if (cn) ", boink_cn" else "" });
            try pt.buf(g.a, pv);
            try g.helpers.append(g.a, .{ .comment = try g.print("# {s} slot argument {d}", .{ try g.locStr(pos), k }), .text = pt });
            try refs.append(g.a, try g.print("boink_arg_{d}_{d}(boink_step, boink_props{s})", .{ site, k, if (cn) ", boink_cn" else "" }));
        }
        const top: ?u32 = if (g.cn_stack.items.len > 0) g.cn_stack.items[g.cn_stack.items.len - 1].top else null;
        try g.slot_sites.append(g.a, .{ .idx = idx, .args = refs.items, .depth = @intCast(g.each_stack.items.len), .cn_top = top });
        return site;
    }

    /// The arguments and the env depth of the render of dynamic slot `site` (C4).
    fn siteCall(g: *Gen, site: u32) E![]const u8 {
        const st = g.slot_sites.items[site];
        var b: std.ArrayList(u8) = .empty;
        try b.appendSlice(g.a, "{");
        for (st.args, 0..) |r, k| try b.print(g.a, "{s} p{d}: {s}", .{ if (k == 0) "" else ",", k, r });
        try b.appendSlice(g.a, if (st.args.len > 0) " }, " else "}, ");
        if (st.cn_top) |t| try b.print(g.a, "boink_cn.k + {d}", .{st.depth - t}) else try b.print(g.a, "boink_step + {d}", .{st.depth});
        return b.items;
    }

    /// `siteCall` in the view (C4): the frame there is `view_cn`.
    fn siteCallView(g: *Gen, site: u32) E![]const u8 {
        const st = g.slot_sites.items[site];
        const cn = if (g.view_cn) |v| v[0 .. v.len - 2] else "boink_cd";
        var b: std.ArrayList(u8) = .empty;
        try b.appendSlice(g.a, "{");
        for (st.args, 0..) |r, k| try b.print(g.a, "{s} p{d}: {s}", .{ if (k == 0) "" else ",", k, try std.mem.replaceOwned(u8, g.a, r, ", boink_cn)", try g.print(", {s})", .{cn})) });
        try b.appendSlice(g.a, if (st.args.len > 0) " }, " else "}, ");
        if (st.cn_top) |t| try b.print(g.a, "{s}.k + {d}", .{ cn, st.depth - t }) else try b.print(g.a, "boink_step + {d}", .{st.depth});
        return b.items;
    }

    /// The slot table of component `tag` (JF7), null without its source.
    fn slotsOf(g: *Gen, tag: []const u8) E!?[]const scopem.Slot {
        const cs = g.opts.comps orelse return null;
        return cs.slotsOf(g.a, tag);
    }

    const ContentState = struct { scope_len: usize, framed: bool };

    /// Enter the content of a use for slot `name` (C4): a frame when the slot is dynamic
    /// (`scope.Slot.dynamic`, or its snippet takes arguments), and the snippet's parameters
    /// in scope as slot arguments.
    fn enterContent(g: *Gen, slots: ?[]const scopem.Slot, name: []const u8, snip: ?*const parse.Snippet, use: UseReads) E!ContentState {
        const len0 = g.scope.items.len;
        var dyn = false;
        if (slots) |ss| for (ss) |sl| if (std.mem.eql(u8, sl.name, name)) {
            dyn = sl.dynamic;
        };
        const sn = snip orelse {
            if (dyn) try g.pushCn(null);
            return .{ .scope_len = len0, .framed = dyn };
        };
        if (sn.params.len == 0) {
            if (dyn) try g.pushCn(null);
            return .{ .scope_len = len0, .framed = dyn };
        }
        const c: u32 = @intCast(std.mem.indexOfScalar(*const parse.Snippet, g.arg_snips.items, sn) orelse blk: {
            try g.arg_snips.append(g.a, sn);
            try g.arg_uses.append(g.a, use);
            break :blk g.arg_snips.items.len - 1;
        });
        g.arg_uses.items[c] = use;
        try g.pushCn(c);
        for (sn.params, 0..) |pm, pos| {
            const pname = pm.text(g.src);
            try g.templateName(pname, pm.start, "slot argument");
            const id: u32 = for (g.args.items, 0..) |x, i| {
                if (x.c == c and x.pos == pos) break @intCast(i);
            } else blk: {
                try g.args.append(g.a, .{ .c = c, .pos = @intCast(pos), .name = pname });
                break :blk @intCast(g.args.items.len - 1);
            };
            try g.scope.append(g.a, .{ .name = pname, .kind = .{ .arg = id } });
        }
        return .{ .scope_len = len0, .framed = true };
    }

    fn pushCn(g: *Gen, arg: ?u32) E!void {
        g.cn = true;
        try g.cn_stack.append(g.a, .{ .top = @intCast(g.each_stack.items.len), .arg = arg });
    }

    fn exitContent(g: *Gen, cs: ContentState) void {
        g.scope.shrinkRetainingCapacity(cs.scope_len);
        if (cs.framed) _ = g.cn_stack.pop();
    }

    /// The content of a use for each slot of the component (JF7), in the order of its slot
    /// table; null when the component renders no slot. Without the component's source (the
    /// language server) the slots are those the use gives.
    fn lowerContent(g: *Gen, el: *const parse.Element, tag: []const u8, use: UseReads) E!?[]const Give {
        var names: std.ArrayList([]const u8) = .empty;
        if (g.opts.comps) |cs| {
            if (try cs.slotsOf(g.a, tag)) |slots| for (slots) |sl| try names.append(g.a, sl.name);
        } else {
            for (el.kids) |k| switch (k) {
                .snippet => |x| try names.append(g.a, x.name.text(g.src)),
                .text => |t| if (!isWs(t.text(g.src)) and !inList(names.items, scopem.default_slot)) try names.append(g.a, scopem.default_slot),
                else => if (!inList(names.items, scopem.default_slot)) try names.append(g.a, scopem.default_slot),
            };
        }
        if (names.items.len == 0) return null;
        g.content_depth += 1;
        defer g.content_depth -= 1;
        const top = g.content_top;
        defer g.content_top = top;
        var out: std.ArrayList(Give) = .empty;
        const slots = try g.slotsOf(tag);
        for (names.items) |name| {
            var roots: ?[]VNode = null;
            var dyn = false;
            if (slots) |ss| for (ss) |sl| if (std.mem.eql(u8, sl.name, name)) {
                dyn = sl.dynamic;
            };
            var arg: ?u32 = null;
            var nargs: u32 = 0;
            for (el.kids) |*k| if (k.* == .snippet and std.mem.eql(u8, k.snippet.name.text(g.src), name)) {
                g.content_top = true;
                const cs = try g.enterContent(slots, name, &k.snippet, use);
                if (cs.framed) {
                    dyn = true;
                    arg = g.cn_stack.items[g.cn_stack.items.len - 1].arg;
                    nargs = @intCast(k.snippet.params.len);
                }
                roots = try g.lower(k.snippet.body, false);
                g.exitContent(cs);
            };
            if (roots == null and std.mem.eql(u8, name, scopem.default_slot) and hasContent(g.src, el)) {
                g.content_top = true;
                const cs = try g.enterContent(slots, name, null, use);
                const loose = try g.lower(el.kids, false);
                g.exitContent(cs);
                if (loose.len > 0) roots = loose;
            }
            try out.append(g.a, .{ .name = name, .roots = roots, .dyn = dyn, .arg = arg, .nargs = nargs });
        }
        return out.items;
    }

    // ---- subscriptions and tasks (4.7) ----

    /// `<boink:port name="ping" on={...} />` and the other kinds of the schema: a `Sub`.
    fn lowerSub(g: *Gen, el: *const parse.Element) E!VNode {
        const sc = g.opts.schema;
        const tag = el.tag.text(g.src);
        const sub = sc.sub(tag["boink:".len..]) orelse {
            var names: std.ArrayList([]const u8) = .empty;
            for (sc.subs) |*x| try names.append(g.a, x.word());
            const list = try schemam.listText(g.a, names.items, "<boink:", ">");
            if (sc.refusedSub(tag["boink:".len..])) |why|
                return g.fail(el.open, "SUBSCRIPTION", "`<{s}>`: {s} The subscriptions are {s}.", .{ tag, why, list });
            return g.fail(el.open, "SUBSCRIPTION", "`<{s}>`: the subscriptions are {s}.", .{ tag, list });
        };
        if (sub.text) return g.lowerTitle(el, tag, sub);
        if (sub.leave) return g.lowerLeave(el, tag);
        if (sub.persist) return g.lowerPersist(el, tag);
        if (sub.query) return g.lowerQuery(el, tag);
        for (el.kids) |k| if (k != .text or !isWs(k.text.text(g.src)))
            return g.fail(el.open, "SUBSCRIPTION", "`<{s}>` has no children: write `<{s} ... />`.", .{ tag, tag });
        var on: ?*const parse.Attr = null;
        var arg: ?[]const u8 = null;
        var key: ?parse.Expr = null;
        // The attribute that gives the argument, for each kind.
        const arg_name = sub.arg;
        for (el.attrs) |*at| {
            const name = at.name.text(g.src);
            if (g.attrKind(at.*) == .on and at.arg.text(g.src).len == 0) {
                on = at;
            } else if (g.attrKind(at.*) == .plain and sub.task and std.mem.eql(u8, name, "key")) {
                key = switch (at.value) {
                    .expr => |e| e,
                    else => return g.fail(at.name.start, "SUBSCRIPTION", "`key={{e}}` takes an expression: the task restarts when it changes.", .{}),
                };
            } else if (g.attrKind(at.*) == .plain and arg_name != null and std.mem.eql(u8, name, arg_name.?)) {
                arg = switch (at.value) {
                    .text => |t| t.text(g.src),
                    else => return g.fail(at.name.start, "SUBSCRIPTION", "`{s}` of `<{s}>` is static text: `{s}=\"...\"`.", .{ name, tag, name }),
                };
            } else return g.fail(at.name.start, "SUBSCRIPTION", "`{s}` on `<{s}>`: it takes {s}`on={{|e| ...}}`.", .{ name, tag, if (arg_name) |an| try g.print("`{s}=\"...\"`{s}", .{ an, if (sub.task) ", `key={e}` and " else " and " }) else if (sub.task) "`key={e}` and " else "" });
        }
        const at = on orelse return g.fail(el.open, "SUBSCRIPTION", "`<{s}>` needs a handler: `on={{|e| ...}}`.", .{tag});
        if (arg_name != null and arg == null and !sub.task)
            return g.fail(el.open, "SUBSCRIPTION", "`<{s}>` needs `{s}=\"...\"`.", .{ tag, arg_name.? });
        switch (sub.check) {
            .any => {},
            .int => _ = std.fmt.parseInt(u64, arg.?, 10) catch
                return g.fail(el.open, "SUBSCRIPTION", "`{s}` of `<{s}>` is a whole number of {s}.", .{ arg_name.?, tag, sub.unit }),
            .words => {
                // `prefers-color-scheme\ndark\nlight`: the word, then its values.
                const f = for (sub.words) |f| {
                    if (std.mem.eql(u8, f.name, arg.?)) break f;
                } else {
                    var names: std.ArrayList(u8) = .empty;
                    for (sub.words, 0..) |f, k| try names.print(g.a, "{s}`{s}`", .{ if (k == 0) "" else if (k + 1 == sub.words.len) " or " else ", ", f.name });
                    return g.fail(el.open, "SUBSCRIPTION", "`{s}` of `<{s}>` is {s}, not `{s}`.", .{ arg_name.?, tag, names.items, arg.? });
                };
                var full: std.ArrayList(u8) = .empty;
                try full.appendSlice(g.a, f.name);
                for (f.values) |v| {
                    try full.append(g.a, '\n');
                    try full.appendSlice(g.a, v);
                }
                arg = full.items;
            },
        }
        try g.checkHandlerValue(at, el);
        // The op's kind: `task` for `<boink:effect>`.
        const kind = sub.kind;
        // The event the host gives the handler: the argument (a port name, a window event), else the kind.
        const event = if (sub.event == .arg) arg.? else kind;
        const h = try g.handler(at, el, event, sub.value, null, .{});
        if (sub.task) {
            if (!h.with) return g.fail(at.value.expr.span.start, "SUBSCRIPTION", "The handler of `<{s}>` starts the task: `on={{|_, ctx| ctx.at(paths).run!(|io, w| ...)}}`.", .{tag});
            // The writer tokens of its `ctx.at` tasks lead the argument (X2b): `>/hits name key`.
            const name = if (h.writers.len > 0) try g.print("{s} {s}", .{ h.writers, arg orelse "" }) else arg orelse "";
            if (key) |e| {
                const kh = try g.simpleHole(e.span.start, try g.print("<{s}> key", .{tag}), "boink_str", e);
                // The argument "name key": the key comes from the `Switch`.
                return .{ .sub = .{ .kind = kind, .arg = try g.strLit(name), .on = h, .key = kh } };
            }
            return .{ .sub = .{ .kind = kind, .arg = try g.strLit(try g.print("{s} ", .{name})), .on = h, .key = null } };
        }
        return .{ .sub = .{ .kind = kind, .arg = try g.strLit(arg orelse ""), .on = h, .key = null } };
    }

    /// RT10, `<boink:title>text {hole}</boink:title>`: a subscription whose argument is the text.
    /// The text is a key hole, so a change of it remounts the node: the host stops the old title
    /// and starts the new one (the shape of the keyed task node, with no handler).
    fn lowerTitle(g: *Gen, el: *const parse.Element, tag: []const u8, sub: *const schemam.Sub) E!VNode {
        if (el.attrs.len > 0)
            return g.fail(el.attrs[0].name.start, "SUBSCRIPTION", "`<{s}>` takes no attributes: write `<{s}>text with {{holes}}</{s}>`.", .{ tag, tag, tag });
        var codes: std.ArrayList(Code) = .empty;
        var r: Buf = .{};
        try r.s(g.a, "Str.join_with([");
        var loc: ?u32 = null;
        var first = true;
        for (el.kids, 0..) |k, i| {
            if (!first) try r.s(g.a, ", ");
            switch (k) {
                .text => |t| {
                    var txt = try decode(g.a, t.text(g.src));
                    if (i == 0) txt = std.mem.trimStart(u8, txt, " \t\r\n");
                    if (i + 1 == el.kids.len) txt = std.mem.trimEnd(u8, txt, " \t\r\n");
                    try r.s(g.a, try g.strLit(txt));
                },
                .expr => |e| {
                    if (loc == null) loc = e.span.start;
                    try codes.append(g.a, g.exprCode(e));
                    try r.buf(g.a, try g.wrapped("boink_str", g.exprCode(e)));
                },
                else => return g.fail(el.open, "SUBSCRIPTION", "`<{s}>` holds text and `{{holes}}` only.", .{tag}),
            }
            first = false;
        }
        try r.s(g.a, "], \"\")");
        const kh = try g.textHole(loc orelse el.open, "<boink:title>", codes.items, r);
        const on: HRef = .{ .event = "title", .mode = 0, .idx = 0, .with = false, .deps = g.holeDeps(kh) };
        return .{ .sub = .{ .kind = sub.kind, .arg = "\"\"", .on = on, .key = kh } };
    }

    /// RT11, `<boink:leave when={e} holds={Path} />`: a `Show` on `when` around a subscription
    /// of kind `leave` whose argument is the level of `holds` (`Path` 0, the default; `Query` 1;
    /// `Fragment` 2). The host counts the mounted ones of each level; nothing fires, so the
    /// node has no handler (the shape of `<boink:title>`'s).
    fn lowerLeave(g: *Gen, el: *const parse.Element, tag: []const u8) E!VNode {
        for (el.kids) |k| if (k != .text or !isWs(k.text.text(g.src)))
            return g.fail(el.open, "SUBSCRIPTION", "`<{s}>` has no children: write `<{s} when={{...}} />`.", .{ tag, tag });
        var when: ?parse.Expr = null;
        var level: []const u8 = "0";
        for (el.attrs) |*at| {
            const name = at.name.text(g.src);
            if (g.attrKind(at.*) == .plain and std.mem.eql(u8, name, "when")) {
                when = switch (at.value) {
                    .expr => |e| e,
                    else => return g.fail(at.name.start, "SUBSCRIPTION", "`when` of `<{s}>` is a `Bool` expression: `when={{draft != \"\"}}`.", .{tag}),
                };
            } else if (g.attrKind(at.*) == .plain and std.mem.eql(u8, name, "holds")) {
                const word = switch (at.value) {
                    .expr => |e| std.mem.trim(u8, g.src[e.span.start..e.span.end], " \t\r\n"),
                    else => "",
                };
                level = if (std.mem.eql(u8, word, "Path")) "0" else if (std.mem.eql(u8, word, "Query")) "1" else if (std.mem.eql(u8, word, "Fragment")) "2" else return g.fail(at.name.start, "LEAVE HOLDS", "`holds` of `<{s}>` is one of the tags `{{Path}}`, `{{Query}}` or `{{Fragment}}`, written as it is: the finest part of the URL whose change counts as leaving. For a choice at run time, write two guards with their own `when`.", .{tag});
            } else return g.fail(at.name.start, "SUBSCRIPTION", "`{s}` on `<{s}>`: it takes `when={{...}}` and `holds={{Path|Query|Fragment}}`.", .{ name, tag });
        }
        const e = when orelse return g.fail(el.open, "SUBSCRIPTION", "`<{s}>` needs `when={{...}}`: leaving asks first while it is true.", .{tag});
        const h = try g.simpleHole(e.span.start, "<boink:leave> when", "boink_flag", e);
        const on: HRef = .{ .event = "leave", .mode = 0, .idx = 0, .with = false, .deps = 0 };
        const kid = try g.a.create(VNode);
        kid.* = .{ .sub = .{ .kind = "leave", .arg = try g.print("\"{s}\"", .{level}), .on = on, .key = null } };
        return .{ .show = .{ .hole = h, .kid = kid } };
    }

    /// ST8, `<boink:persist stored={key} bind:value={path} onproblem={|p| ...} />`: the plain view
    /// `View.persist(key, Lens.new(<read of path>, <write of path>), |boink_p, boink_m|
    /// boink_problems(k, boink_m, boink_p))`. The handler is an arm of `boink_problems`, whose
    /// event is a `Stored.Problem` (not the text of `boink_acts`). As a plain view, it goes
    /// where `{@render View at path}` goes: not in an `{#each}`, a component or an await part.
    fn lowerPersist(g: *Gen, el: *const parse.Element, tag: []const u8) E!VNode {
        for (el.kids) |k| if (k != .text or !isWs(k.text.text(g.src)))
            return g.fail(el.open, "PERSIST", "`<{s}>` has no children: write `<{s} stored={{...}} bind:value={{...}} onproblem={{|p| ...}} />`.", .{ tag, tag });
        if (g.component or g.each_stack.items.len > 0 or g.content_depth > 0 or g.cur_part != null)
            return g.fail(el.open, "PERSIST", "`<{s}>` goes in the template of an app, outside an `{{#each}}`, the content of a component use and the parts of an `{{#await}}`: it keeps one model path for as long as it is mounted.", .{tag});
        var stored: ?parse.Expr = null;
        var bind: ?*const parse.Attr = null;
        var on: ?*const parse.Attr = null;
        for (el.attrs) |*at| {
            const name = at.name.text(g.src);
            const kind = g.attrKind(at.*);
            if (kind == .plain and std.mem.eql(u8, name, "stored")) {
                stored = switch (at.value) {
                    .expr => |e| e,
                    else => return g.fail(at.name.start, "PERSIST", "`stored` of `<{s}>` is a `Stored` key: `stored={{Prefs.theme}}`.", .{tag}),
                };
            } else if (kind == .bind and std.mem.eql(u8, at.arg.text(g.src), "value") and at.value == .expr) {
                bind = at;
            } else if (kind == .on and std.mem.eql(u8, at.arg.text(g.src), "problem")) {
                on = at;
            } else return g.fail(at.name.start, "PERSIST", "`{s}` on `<{s}>`: it takes `stored={{key}}`, `bind:value={{path}}` and `onproblem={{|p| ...}}`.", .{ name, tag });
        }
        const se = stored orelse return g.fail(el.open, "PERSIST", "`<{s}>` needs `stored={{key}}`: the `Stored` key that keeps the value.", .{tag});
        const ba = bind orelse return g.fail(el.open, "PERSIST", "`<{s}>` needs `bind:value={{path}}`: the model path that it keeps stored.", .{tag});
        const ha = on orelse return g.fail(el.open, "PERSIST", "`<{s}>` needs `onproblem={{|p| ...}}`: a read or write that fails (a full storage, a value that does not decode) goes there; `Stored.describe(p)` words it.", .{tag});
        // The key is built one time, as a plain view: it cannot read the model.
        const sc = g.exprCode(se);
        for (try g.uses(sc)) |u| if (g.resolve(u.name) != null)
            return g.fail(u.start, "PERSIST", "`stored` of `<{s}>` is a key built one time: it cannot read `{s}`.", .{ tag, u.name });
        // The path: a model field path.
        const be = ba.value.expr;
        const pp = try g.asPath(g.src, be.toks) orelse
            return g.fail(be.span.start, "PERSIST", "`bind:value` of `<{s}>` is a model path: `bind:value={{prefs.theme}}`.", .{tag});
        const p = try g.place(pp.root, pp.path) orelse
            return g.fail(be.span.start, "PERSIST", "`{s}` is not a model field.", .{pp.root});
        if (p.root != .field) return g.fail(be.span.start, "PERSIST", "`bind:value` of `<{s}>` is a path of the model, not of `{s}`.", .{ tag, pp.root });
        // The handler: an act rendered with the acts' rules, then moved to `boink_problems`.
        try g.checkHandlerValue(ha, el);
        const saved_ev = g.uses_ev;
        const h = try g.handler(ha, el, "problem", "", null, .{});
        g.uses_ev = saved_ev;
        if (h.with) return g.fail(ha.value.expr.span.start, "PERSIST", "`onproblem` of `<{s}>` changes the model only: it has no `Ctx`.", .{tag});
        const arm = g.acts.pop().?;
        try g.problems.append(g.a, arm);
        try g.addImport("import core.Lens");
        try g.addImport("import core.Stored");
        var full: std.ArrayList([]const u8) = .empty;
        try full.append(g.a, p.root.field);
        try full.appendSlice(g.a, p.path);
        const read = try g.joinPath("boink_m", full.items);
        var b: Buf = .{};
        try b.s(g.a, "View.persist(");
        try b.buf(g.a, try g.codeBuf(sc));
        try b.f(g.a, ", Lens.new(|boink_m| {s}, |boink_m, boink_g| ", .{read});
        try b.buf(g.a, try g.pathUpdate("boink_m", full.items, try Buf.of(g.a, try g.print("boink_g({s})", .{read}))));
        try b.f(g.a, "), |boink_p, boink_m| boink_problems({d}, boink_m, boink_p))", .{g.problems.items.len - 1});
        // It reads and writes the path, and the handler writes its own set.
        const deps = (try g.placeBits(p)) | h.deps;
        try g.ex_scopes.append(g.a, .{ .pos = se.span.start, .what = "<boink:persist>", .deps = deps });
        return .{ .raw = .{ .buf = b, .labels = try g.labelsOf(deps) } };
    }

    /// F11, `<boink:query key={...} bind:value={path} max_age={ms} load={f} />`: the plain view
    /// `View.query(|boink_m| <key>, Lens.new(<read of path>, <write of path>), <ms>, <f>)`. The key
    /// reads the model (a text hole); `max_age` (default 0) and `load` are built one time and
    /// read no model. The path is a `Query` in the model. It goes where `<boink:persist>` goes.
    fn lowerQuery(g: *Gen, el: *const parse.Element, tag: []const u8) E!VNode {
        for (el.kids) |k| if (k != .text or !isWs(k.text.text(g.src)))
            return g.fail(el.open, "QUERY", "`<{s}>` has no children: write `<{s} key={{...}} bind:value={{...}} load={{...}} />`.", .{ tag, tag });
        if (g.component or g.each_stack.items.len > 0 or g.content_depth > 0 or g.cur_part != null)
            return g.fail(el.open, "QUERY", "`<{s}>` goes in the template of an app, outside an `{{#each}}`, the content of a component use and the parts of an `{{#await}}`: it keeps one cache entry loaded for as long as it is mounted.", .{tag});
        var key: ?parse.Expr = null;
        var age: ?parse.Expr = null;
        var load: ?parse.Expr = null;
        var bind: ?*const parse.Attr = null;
        for (el.attrs) |*at| {
            const name = at.name.text(g.src);
            const kind = g.attrKind(at.*);
            const val: ?parse.Expr = switch (at.value) {
                .expr => |e| e,
                else => null,
            };
            if (kind == .plain and std.mem.eql(u8, name, "key")) {
                key = val orelse return g.fail(at.name.start, "QUERY", "`key` of `<{s}>` is a `Str` expression: `key={{\"users/${{user_id}}\"}}`.", .{tag});
            } else if (kind == .plain and std.mem.eql(u8, name, "max_age")) {
                age = val orelse return g.fail(at.name.start, "QUERY", "`max_age` of `<{s}>` is a number of milliseconds: `max_age={{60_000}}`.", .{tag});
            } else if (kind == .plain and std.mem.eql(u8, name, "load")) {
                load = val orelse return g.fail(at.name.start, "QUERY", "`load` of `<{s}>` is a function `Str, Io(Model) => Try(a, [Canceled, ..e])`: `load={{load_user!}}`.", .{tag});
            } else if (kind == .bind and std.mem.eql(u8, at.arg.text(g.src), "value") and at.value == .expr) {
                bind = at;
            } else return g.fail(at.name.start, "QUERY", "`{s}` on `<{s}>`: it takes `key={{...}}`, `bind:value={{path}}`, `max_age={{ms}}` and `load={{...}}`.", .{ name, tag });
        }
        const ke = key orelse return g.fail(el.open, "QUERY", "`<{s}>` needs `key={{...}}`: the `Str` that names the value in the cache.", .{tag});
        const ba = bind orelse return g.fail(el.open, "QUERY", "`<{s}>` needs `bind:value={{path}}`: the model path of the `Query` cache.", .{tag});
        const le = load orelse return g.fail(el.open, "QUERY", "`<{s}>` needs `load={{...}}`: the function that loads the value of a key.", .{tag});
        // `max_age` and `load` are built one time: they cannot read the model.
        const lc = g.exprCode(le);
        for (try g.uses(lc)) |u| if ((try g.place(u.name, &.{})) != null)
            return g.fail(u.start, "QUERY", "`load` of `<{s}>` is a function built one time: it cannot read `{s}`; it gets the key and an `Io` that reads the model.", .{ tag, u.name });
        var ac: ?Code = null;
        if (age) |e| {
            const c = g.exprCode(e);
            for (try g.uses(c)) |u| if ((try g.place(u.name, &.{})) != null)
                return g.fail(u.start, "QUERY", "`max_age` of `<{s}>` is built one time: it cannot read `{s}`.", .{ tag, u.name });
            ac = c;
        }
        // The path: a model field path.
        const be = ba.value.expr;
        const pp = try g.asPath(g.src, be.toks) orelse
            return g.fail(be.span.start, "QUERY", "`bind:value` of `<{s}>` is a model path: `bind:value={{users}}`.", .{tag});
        const p = try g.place(pp.root, pp.path) orelse
            return g.fail(be.span.start, "QUERY", "`{s}` is not a model field.", .{pp.root});
        if (p.root != .field) return g.fail(be.span.start, "QUERY", "`bind:value` of `<{s}>` is a path of the model, not of `{s}`.", .{ tag, pp.root });
        // The key: a text hole of the model.
        const kc = g.exprCode(ke);
        const kdeps = try g.readSet(try g.bindings(&.{kc}, null));
        const kh = try g.simpleHole(ke.span.start, "<boink:query> key", "boink_str", ke);
        try g.addImport("import core.Lens");
        var full: std.ArrayList([]const u8) = .empty;
        try full.append(g.a, p.root.field);
        try full.appendSlice(g.a, p.path);
        const read = try g.joinPath("boink_m", full.items);
        var b: Buf = .{};
        try b.f(g.a, "View.query(|boink_m| ({s})(boink_m, [], 0), Lens.new(|boink_m| {s}, |boink_m, boink_g| ", .{ try g.tRef(kh), read });
        try b.buf(g.a, try g.pathUpdate("boink_m", full.items, try Buf.of(g.a, try g.print("boink_g({s})", .{read}))));
        try b.s(g.a, "), ");
        // A `<script module>` item is bound by a prelude line (`load_user! = Users.load_user!`).
        if (ac) |c| try b.buf(g.a, try g.constText(c, try g.bindings(&.{c}, null), "boink_m")) else try b.s(g.a, "0");
        try b.s(g.a, ", ");
        try b.buf(g.a, try g.constText(lc, try g.bindings(&.{lc}, null), "boink_m"));
        try b.s(g.a, ")");
        // It reads the key's fields and the path, and its load writes the path.
        const deps = (try g.placeBits(p)) | kdeps;
        try g.ex_scopes.append(g.a, .{ .pos = ke.span.start, .what = "<boink:query>", .deps = deps });
        return .{ .raw = .{ .buf = b, .labels = try g.labelsOf(deps) } };
    }

    /// `Sub("port", "ping", boink_on(...))`, or the task node under its key.
    fn subText(g: *Gen, x: @FieldType(VNode, "sub")) ![]const u8 {
        if (std.mem.eql(u8, x.kind, "title")) {
            const kn = try g.keyName();
            return g.print("Switch(0, {s}, |{s}| Sub(\"title\", {s}, On(\"title\", 0, Pure(|boink_m, _, _, _| boink_m))))", .{ try g.tRef(x.key.?), kn, kn });
        }
        if (std.mem.eql(u8, x.kind, "leave")) return g.print("Sub(\"leave\", {s}, On(\"leave\", 0, Pure(|boink_m, _, _, _| boink_m)))", .{x.arg});
        const h = try g.hrefText(x.on);
        if (x.key) |kh| {
            // `"name ${boink_key}"`: the literal of the name, then the key.
            const name_lit = x.arg[0 .. x.arg.len - 1];
            const kn = try g.keyName();
            const sub = try g.print("Sub(\"{s}\", {s} ${{{s}}}\", {s})", .{ x.kind, name_lit, kn, h });
            // The view lowering: the task is the root of the branch; its write set is a
            // scope around it (a subscription op has no labels of its own).
            const ws: ?[]const u8 = if (g.viewLabels() and !g.component) try g.scopeLit(x.on.deps) else null;
            if (ws) |w| if (!std.mem.eql(u8, w, "/")) {
                g.used_scope = true;
                return g.print("Switch(0, {s}, |{s}| boink_scope(\"{s}\", {s}))", .{ try g.tRef(kh), kn, w, sub });
            };
            return g.print("Switch(0, {s}, |{s}| {s})", .{ try g.tRef(kh), kn, sub });
        }
        return g.print("Sub(\"{s}\", {s}, {s})", .{ x.kind, x.arg, h });
    }

    // ---- P7/P8: code of holes and handlers ----

    /// A name the code reads, and the paths under it that it reads (W3): one for each use,
    /// `todo.done` gives `done`, `todo` gives the empty path (all of it).
    /// `own`: a constant that binds its names in a block of its own (`foreign`): those names.
    /// `why`: the script function that makes a use read all of the name, for `boink explain`.
    const Bound = struct { name: []const u8, kind: BindKind, paths: std.ArrayList([]const []const u8) = .empty, own: ?[]Bound = null, why: []const u8 = "" };

    /// The paths a use reads, relative to its name, or a call under its argument. `why`: the
    /// script function that made one of them the whole value ("": none).
    const Reads = struct { paths: []const []const []const u8, why: []const u8 = "" };

    /// Where a use's type comes from (`useType`).
    const TypeRoot = union(enum) {
        /// A template name.
        bind: BindKind,
        /// A local of a script function: its type text. Null: unknown.
        text: ?[]const u8,
    };

    /// A code and its free names.
    const UsesOf = struct { c: Code, us: []const lex.Use };

    /// Each token of `name` in `c` is one of its free uses `us`. If not, it is a binder, or a
    /// read that the scan of free names takes for a local: `name` is not narrowed. A field
    /// (`.name`) and a label (`name:`) are not uses. In a code with a multi-line string (`\\`),
    /// which the lexer does not know, no name is accounted for.
    fn accounted(c: Code, us: []const lex.Use, name: []const u8) bool {
        if (hasMultiLine(c.buf, c.toks)) return false;
        var n: usize = 0;
        for (us) |u| if (std.mem.eql(u8, u.name, name)) {
            n += 1;
        };
        for (c.toks, 0..) |t, i| {
            if (!isWord(c.buf, t, name)) continue;
            if (i > 0 and c.toks[i - 1].kind == .dot) continue;
            if (i + 1 < c.toks.len and c.toks[i + 1].kind == .colon) continue;
            if (n == 0) return false;
            n -= 1;
        }
        return n == 0;
    }

    /// Append `path`, unless a path in the list already reads it. Shared calls make the same
    /// paths again and again (`f(m)` two times in each function of a chain). Past
    /// `max_paths` the result is false: the name is read whole.
    fn addPath(g: *Gen, out: *std.ArrayList([]const []const u8), path: []const []const u8) !bool {
        for (out.items) |q| if (q.len <= path.len) {
            for (q, path[0..q.len]) |x, y| {
                if (!std.mem.eql(u8, x, y)) break;
            } else return true;
        };
        if (out.items.len >= max_paths) return false;
        try out.append(g.a, path);
        return true;
    }
    /// As many as a label table has paths (`pathBit`).
    const max_paths = 64;

    fn tokAt(t: []const lex.Tok, start: u32) ?usize {
        for (t, 0..) |tk, k| if (tk.start == start) return k;
        return null;
    }

    /// A name in the code of the constant `k` is another binding (or none) where the first `at`
    /// bindings are in scope: a snippet argument is read in the snippet, whose names can
    /// be the names of its caller. A binder in the code counts too: it needs only a block more.
    fn foreign(g: *Gen, k: @FieldType(BindKind, "const_"), at: usize) bool {
        const c = k.code;
        for (c.toks, 0..) |t, i| {
            if (t.kind != .lower or (i > 0 and c.toks[i - 1].kind == .dot)) continue;
            if (i + 1 < c.toks.len and c.toks[i + 1].kind == .colon) continue;
            const name = c.buf[t.start..t.end];
            if (g.bindingAt(name, k.scope_len) != g.bindingAt(name, at)) return true;
        }
        // The lexer does not know the names of a multi-line string.
        if (!hasMultiLine(c.buf, c.toks)) return false;
        for (g.scope.items[@min(k.scope_len, at)..at]) |b| if (b.kind == .barrier) return true;
        return false;
    }

    /// The first reason that a script function gave for `model` (or a snippet's name for it)
    /// read whole: a prop is all by itself, and another name read whole is its own path.
    fn boundWhy(bs: []const Bound) []const u8 {
        for (bs) |b| if (b.why.len > 0 and (b.kind == .model or b.kind == .alias)) return b.why;
        return "";
    }

    /// The template names of `c`, each with the paths it reads, appended to `out`,
    /// and the codes it looked at, to `codes` (`boundIn`). The names of a constant go into
    /// `out` too when they are the same bindings where `out` is bound (`at`); else they are
    /// in its `own`, since one name cannot be two bindings.
    fn addBound(g: *Gen, out: *std.ArrayList(Bound), codes: *std.ArrayList(UsesOf), c: Code, scope_len: usize, at: usize, exclude: ?[]const u8) E!void {
        const us = try g.uses(c);
        try codes.append(g.a, .{ .c = c, .us = us });
        try g.moduleShadow(c, us, scope_len);
        for (us) |u| {
            if (exclude) |x| if (std.mem.eql(u8, x, u.name)) continue;
            if (for (g.pat_skip) |pn| {
                if (std.mem.eql(u8, pn.name, u.name)) break true;
            } else false) continue;
            const b = g.resolveIn(u.name, scope_len) orelse continue;
            const own = b == .const_ and g.foreign(b.const_, at);
            if (b == .const_ and !own and !g.payPlaced(b.const_)) try g.addBound(out, codes, b.const_.code, b.const_.scope_len, at, exclude);
            const r = try g.usePaths(c, us, u, .{ .bind = b }, scope_len);
            const why = for (r.paths) |q| {
                if (q.len == 0) break r.why;
            } else "";
            for (out.items) |*o| {
                if (std.mem.eql(u8, o.name, u.name)) {
                    try o.paths.appendSlice(g.a, r.paths);
                    if (o.why.len == 0) o.why = why;
                    break;
                }
            } else {
                var bound: Bound = .{ .name = u.name, .kind = b, .why = why };
                if (own) bound.own = try g.boundIn(&.{b.const_.code}, b.const_.scope_len, null);
                try bound.paths.appendSlice(g.a, r.paths);
                try out.append(g.a, bound);
            }
        }
    }

    /// DS4: code that uses a `<script module>` item `left` free gets the prelude line
    /// `left = T.left`; a Roc binder `left` in the same code would redeclare it (Roc's
    /// "duplicate definition"). A binder alone, with no free use, gets no line.
    fn moduleShadow(g: *Gen, c: Code, us: []const lex.Use, scope_len: usize) E!void {
        var any = false;
        for (us) |u| if (g.resolveIn(u.name, scope_len)) |b| if (b == .module_item) {
            any = true;
        };
        if (!any) return;
        var binders: std.ArrayList(lex.Use) = .empty;
        _ = lex.freeUsesBinders(g.a, c.buf, c.toks, &binders) catch return error.OutOfMemory;
        for (binders.items) |b| {
            const k = g.resolveIn(b.name, scope_len) orelse continue;
            if (k != .module_item) continue;
            for (us) |u| {
                if (std.mem.eql(u8, u.name, b.name)) break;
            } else continue;
            const pos = if (c.mapped) b.start else c.srcAt(b.start) orelse c.start;
            return g.fail(pos, "NAME CLASH", "`{s}` is bound here by Roc (a `match` pattern, a `for` pattern, a lambda parameter or a local) and is an item of `<script module>` that this code also uses: rename the binder, or write `{s}{s}`.", .{ b.name, g.arg_names.module, b.name });
        }
    }

    /// List functions whose one argument is a function of an item: `xs.all(|t| t.done)`.
    /// These return a value the lambda computes from the fields it reads.
    const item_fns = [_][]const u8{ "all", "any", "count_if", "map", "find_first_index", "find_last_index" };
    /// These return items (RS1): the code past the call can read any field of them, so
    /// they narrow only when `.len()` or `.is_empty()` comes directly after the call.
    const item_list_fns = [_][]const u8{ "keep_if", "drop_if", "find_first", "find_last" };

    /// The type text of the place `root.path` names, when the script declares it: the Model
    /// field types and the script's aliases, as for an each's item type, or the annotation
    /// of a script function. Null when unknown.
    fn useType(g: *Gen, root: TypeRoot, path: []const []const u8) !?[]const u8 {
        var ty: ?[]const u8 = null;
        var rest = path;
        switch (root) {
            .text => |t| ty = t,
            .bind => |b| switch (b) {
                .field => |fname| ty = g.fieldType(fname),
                .item => |id| ty = g.eaches.items[id].item_type,
                .model => {
                    if (path.len == 0) return null;
                    ty = g.fieldType(path[0]);
                    rest = path[1..];
                },
                .alias => |al| {
                    const r = g.resolveIn(al.root, al.scope_len) orelse return null;
                    return g.useType(.{ .bind = r }, try g.concatPath(al.path, path));
                },
                else => return null,
            },
        }
        for (rest) |seg| ty = if (ty) |t| try g.fieldOfType(t, seg) else null;
        return ty;
    }

    /// The type is `List(...)`, directly or through a script alias (RS2: a nominal type
    /// with a method named `any` is not a list).
    fn isListType(g: *Gen, ty: []const u8) bool {
        var t = std.mem.trim(u8, ty, " \t\r\n");
        for (g.aliases) |al| if (std.mem.eql(u8, al.name, t)) {
            t = std.mem.trim(u8, al.body, " \t\r\n");
        };
        return std.mem.startsWith(u8, t, "List(") and t[t.len - 1] == ')';
    }

    /// The paths a use reads, relative to its name: its field chain, or, when the chain
    /// is a list given to an item function whose lambda literal reads only fields of its
    /// item, the chain and each of those fields (W3: `todos.all(|t| t.done)` reads
    /// `todos.done`, so a write of `todos.draft` misses it; a write of `todos` reaches
    /// it at the dot). A chained call with a lambda after it reads the items again: the
    /// whole chain. The chain narrows only when its declared type is `List(...)` (RS2),
    /// and a function that returns items only when `.len()` or `.is_empty()` follows (RS1).
    /// An argument of a script function (`left(model)`, `visible(filter, t)`) reads what the
    /// function reads under it (`argReads`), also the item in the lambda.
    /// `scope_len`: the template names in scope in `c` (0 in the body of a script function).
    fn usePaths(g: *Gen, c: Code, us: []const lex.Use, u: lex.Use, root: TypeRoot, scope_len: usize) E!Reads {
        const whole: Reads = .{ .paths = try g.a.dupe([]const []const u8, &.{u.path}) };
        const t = c.toks;
        const buf = c.buf;
        const at = tokAt(t, u.start) orelse return whole;
        const j = at + 1 + 2 * u.path.len;
        if (try g.argReads(c, us, at, j, u.path, scope_len)) |r| return r;
        if (j + 6 >= t.len or t[j].kind != .dot or t[j + 1].kind != .lower or t[j + 2].kind != .lparen) return whole;
        const fname = buf[t[j + 1].start..t[j + 1].end];
        const returns_items = inList(&item_list_fns, fname);
        if (!returns_items and !inList(&item_fns, fname)) return whole;
        if (t[j + 3].kind != .pipe or t[j + 4].kind != .lower or t[j + 5].kind != .pipe) return whole;
        const close = lex.matching(t, j + 2) orelse return whole;
        if (close <= j + 6) return whole;
        const ty = try g.useType(root, u.path) orelse return whole;
        if (!g.isListType(ty)) return whole;
        if (returns_items) {
            if (close + 4 >= t.len or t[close + 1].kind != .dot or t[close + 2].kind != .lower or t[close + 3].kind != .lparen or t[close + 4].kind != .rparen) return whole;
            const after = buf[t[close + 2].start..t[close + 2].end];
            if (!std.mem.eql(u8, after, "len") and !std.mem.eql(u8, after, "is_empty")) return whole;
        }
        const param = buf[t[j + 4].start..t[j + 4].end];
        // A call chained on the result that takes a lambda: the items are read again.
        var k = close + 1;
        while (k + 2 < t.len and t[k].kind == .dot and t[k + 1].kind == .lower and t[k + 2].kind == .lparen) {
            const end = lex.matching(t, k + 2) orelse return whole;
            for (t[k + 3 .. end]) |x| if (x.kind == .pipe) return whole;
            k = end + 1;
        }
        var out: std.ArrayList([]const []const u8) = .empty;
        var i = j + 6;
        while (i < close) : (i += 1) {
            const x = t[i];
            if (x.kind != .lower or !std.mem.eql(u8, buf[x.start..x.end], param)) continue;
            if (t[i - 1].kind == .dot) continue;
            var chain: std.ArrayList([]const u8) = .empty;
            var n = i + 1;
            while (n + 1 < close and t[n].kind == .dot and t[n + 1].kind == .lower) : (n += 2) {
                if (n + 2 < t.len and t[n + 2].kind == .lparen) break;
                try chain.append(g.a, buf[t[n + 1].start..t[n + 1].end]);
            }
            // A script function of the item (`visible(filter, t)`): what it reads of it.
            if (try g.argReads(c, us, i, n, chain.items, scope_len)) |r| {
                for (r.paths) |q| {
                    if (q.len == 0) return .{ .paths = whole.paths, .why = r.why };
                    if (!try g.addPath(&out, try g.concatPath(u.path, q))) return whole;
                }
                continue;
            }
            // The item itself (`{ ..t, ... }`): all of it.
            if (chain.items.len == 0) return whole;
            if (!try g.addPath(&out, try g.concatPath(u.path, chain.items))) return whole;
        }
        if (out.items.len == 0) return whole;
        return .{ .paths = out.items };
    }

    // ---- script functions: the paths a call reads (5.5) ----

    /// A definition of `<script>`: a function `name = |p, { a, b, .. }| body`, or a name that
    /// boink cannot follow (`why`).
    const ScriptFn = struct {
        name: []const u8,
        pos: u32,
        /// Why a call is not followed ("": it is).
        why: []const u8 = "",
        params: []Param = &.{},
        body: Code = undefined,
        uses: []lex.Use = &.{},
        /// A call of it was looked at: it has a `function` row in `boink explain`.
        called: bool = false,
        /// An item of `<script module>` (DS4): called as `T.name(` or bare where `name`
        /// resolves to it; its `function` row names it `T.name`.
        module: bool = false,
        /// The definition is a lambda (a function, not a value): `{left}` shows nothing.
        lambda: bool = false,

        const Param = struct {
            toks: []const lex.Tok,
            /// The type text in the annotation. Null: unknown.
            ty: ?[]const u8 = null,
            state: enum { none, busy, done } = .none,
            reads: Reads = .{ .paths = whole_path },

            fn text(p: Param, src: []const u8) []const u8 {
                return if (p.toks.len == 0) "" else src[p.toks[0].start..p.toks[p.toks.len - 1].end];
            }
        };
    };
    const whole_path: []const []const []const u8 = &.{&.{}};

    const Col0 = union(enum) { def: []const u8, annotation: []const u8, other, body };

    /// What the line of a script that starts at `p` is, by its column 0. `body`: a part of the
    /// text before it (an indented line, `else`, `}`, `.concat(...)`, `Str.concat(...)`).
    fn col0(src: []const u8, p: usize, end: usize) Col0 {
        const line = src[p .. std.mem.indexOfScalarPos(u8, src[0..end], p, '\n') orelse end];
        if (line.len == 0 or !(std.ascii.isAlphabetic(line[0]) or line[0] == '_')) return .body;
        var q: usize = 0;
        while (q < line.len and (std.ascii.isAlphanumeric(line[q]) or line[q] == '_' or line[q] == '!')) q += 1;
        // `name!=x` is `name != x`.
        if (q > 0 and q < line.len and line[q - 1] == '!' and line[q] == '=') q -= 1;
        const name = line[0..q];
        if (std.mem.eql(u8, name, "expect") or std.mem.eql(u8, name, "import")) return .other;
        // `Name(a) :`, `Name :=`, `Name ::`: a type.
        if (std.ascii.isUpper(line[0]) and q < line.len and line[q] == '(') q = (std.mem.indexOfScalarPos(u8, line, q, ')') orelse return .body) + 1;
        while (q < line.len and (line[q] == ' ' or line[q] == '\t')) q += 1;
        if (q == line.len) return .body;
        if (line[q] == ':') return if (std.ascii.isUpper(line[0])) .other else .{ .annotation = name };
        if (line[q] != '=' or std.ascii.isUpper(line[0])) return .body;
        if (q + 1 < line.len and (line[q + 1] == '=' or line[q + 1] == '>')) return .body;
        return .{ .def = name };
    }

    fn nextLine(src: []const u8, p: usize, end: usize) usize {
        return if (std.mem.indexOfScalarPos(u8, src[0..end], p, '\n')) |nl| nl + 1 else end;
    }

    /// The definitions of the script text `copy`, in `fns`. boink copies that text unchanged
    /// (`emitCopy`), so what a function reads there is what the program reads. The text of a
    /// definition goes to the next column-0 line that starts a definition, an annotation, a
    /// type, an `expect` or an `import`; a text that does not lex is not followed.
    /// `module`: the text is the `<script module>`'s (DS4); its entries join the same table.
    /// boink scans it in the `.boink` source, where its lines start at column 0, not in the
    /// emitted text, which has one tab before each line.
    fn scanFns(g: *Gen, copy: parse.Span, scripts: []const parse.Script, module: bool) E!void {
        var out: std.ArrayList(ScriptFn) = .empty;
        try out.appendSlice(g.a, g.fns);
        const first = out.items.len;
        const src = g.src;
        const end: usize = copy.end;
        const exposed = try exposedIn(g.a, src, scripts);
        var defs: std.ArrayList([]const u8) = .empty;
        var p: usize = copy.start;
        var ann: ?struct { name: []const u8, text: []const u8 } = null;
        while (p < end) {
            const at = p;
            const line = col0(src, p, end);
            p = nextLine(src, p, end);
            while (p < end and col0(src, p, end) == .body) p = nextLine(src, p, end);
            try defNames(g.a, src, at, p, &defs);
            switch (line) {
                .body, .other => ann = null,
                .annotation => |name| {
                    const colon = std.mem.indexOfScalarPos(u8, src, at + name.len, ':').?;
                    ann = .{ .name = name, .text = src[colon + 1 .. p] };
                },
                .def => |name| {
                    const eq = std.mem.indexOfScalarPos(u8, src, at + name.len, '=').?;
                    const of: ?[]const u8 = if (ann) |x| (if (std.mem.eql(u8, x.name, name)) x.text else null) else null;
                    var f: ScriptFn = .{ .name = name, .pos = @intCast(at), .module = module };
                    f.why = try g.readFn(&f, eq + 1, p, of);
                    ann = null;
                    if (inList(exposed, name)) f.why = "an imported name";
                    try out.append(g.a, f);
                },
            }
        }
        // A name defined two times, in any place of the script (a local, an indented line,
        // `left` and `= ...` on two lines): which one a call means is not known.
        for (out.items[first..]) |*f| {
            var n: usize = 0;
            for (defs.items) |d| if (std.mem.eql(u8, d, f.name)) {
                n += 1;
            };
            if (n != 1) f.why = "can be defined twice";
        }
        g.fns = out.items;
    }

    /// The parameters and the body of the definition whose text is `src[from..end]`. The
    /// result: why a call of it is not followed, or "".
    fn readFn(g: *Gen, f: *ScriptFn, from: usize, end: usize, annotation: ?[]const u8) E![]const u8 {
        const src = g.src;
        if (f.name[f.name.len - 1] == '!') return "an effect";
        var ep: u32 = 0;
        // The lexer does not know a multi-line string (`\\`).
        const toks = lex.lexAll(g.a, src, from, end, &ep) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return "does not lex",
        };
        if (hasMultiLine(src, toks)) return "multi-line string";
        if (toks.len < 3 or toks[0].kind != .pipe) return "not a lambda";
        var ps: std.ArrayList(ScriptFn.Param) = .empty;
        const close = try splitParams(g.a, toks, &ps) orelse return "not a lambda";
        f.params = ps.items;
        f.lambda = true;
        if (close + 1 >= toks.len) return "does not lex";
        if (annotation) |t| {
            const tys = try annTypes(g.a, t) orelse return "an effect";
            if (tys.len == ps.items.len) for (ps.items, tys) |*x, ty| {
                x.ty = ty;
            };
        }
        f.body = codeOf(src, toks[close + 1 ..], true);
        f.uses = try g.uses(f.body);
        return "";
    }

    /// The names that the text `src[from..end]` defines at its top level, appended to `out`:
    /// each name before a `=`, and each name of a pattern before one (`{ a, b } = r`). In a text
    /// that does not lex, or with a multi-line string, boink cannot tell a string or a comment
    /// from code: with a pattern or a `#` in it, each word is one.
    fn defNames(a: Allocator, src: []const u8, from: usize, end: usize, out: *std.ArrayList([]const u8)) !void {
        var ep: u32 = 0;
        const lexed: ?[]const lex.Tok = lex.lexAll(a, src, from, end, &ep) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => null,
        };
        if (lexed) |toks| if (!hasMultiLine(src, toks)) {
            var level: usize = 0;
            for (toks, 0..) |t, i| {
                switch (t.kind) {
                    .lbrace, .lparen, .lbrack => level += 1,
                    .rbrace, .rparen, .rbrack => level -= 1,
                    else => {},
                }
                // In brackets: a local of a block, or a method of a type.
                if (t.kind != .eq or i == 0 or level > 0) continue;
                const b = toks[i - 1];
                if (b.kind == .lower) try out.append(a, src[b.start..b.end]);
                if (b.kind != .rbrace and b.kind != .rparen and b.kind != .rbrack) continue;
                var depth: usize = 0;
                var k = i;
                while (k > 0) {
                    k -= 1;
                    switch (toks[k].kind) {
                        .rbrace, .rparen, .rbrack => depth += 1,
                        .lbrace, .lparen, .lbrack => {
                            depth -= 1;
                            if (depth == 0) break;
                        },
                        .lower => if (toks[k + 1].kind != .colon) try out.append(a, src[toks[k].start..toks[k].end]),
                        else => {},
                    }
                }
            }
            return;
        };
        var each_word = std.mem.indexOfScalar(u8, src[from..end], '#') != null;
        const first = out.items.len;
        var p = from;
        while (std.mem.indexOfScalarPos(u8, src[0..end], p, '=')) |eq| {
            p = eq + 1;
            if (p < end and (src[p] == '=' or src[p] == '>')) {
                p += 1;
                continue;
            }
            var q = eq;
            while (q > from and std.ascii.isWhitespace(src[q - 1])) q -= 1;
            const e = q;
            while (q > from and isNameChar(src[q - 1])) q -= 1;
            if (q < e) try out.append(a, src[q..e]) else if (q > from and std.mem.indexOfScalar(u8, "!<>", src[q - 1]) == null) each_word = true;
        }
        if (!each_word) return;
        // Its own name, which the text starts with, is one definition.
        out.items.len = first;
        p = from;
        var own: []const u8 = "";
        while (p < end) : (p += 1) {
            if (!isNameChar(src[p])) continue;
            const w = p;
            while (p < end and isNameChar(src[p])) p += 1;
            if (w == from) own = src[w..p];
            if (w == from or !std.mem.eql(u8, own, src[w..p])) try out.append(a, src[w..p]);
        }
    }

    /// The names that the `import` statements of the scripts expose, also on more than one line.
    fn exposedIn(a: Allocator, src: []const u8, scripts: []const parse.Script) ![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        for (scripts) |s| {
            // The words, with no comments.
            var words: std.ArrayList([]const u8) = .empty;
            var lines = std.mem.splitScalar(u8, src[s.body.start..s.body.end], '\n');
            while (lines.next()) |line| {
                const code = if (std.mem.indexOfScalar(u8, line, '#')) |h| line[0..h] else line;
                var p: usize = 0;
                while (p < code.len) : (p += 1) {
                    if (std.mem.indexOfScalar(u8, "[],", code[p]) != null) try words.append(a, code[p .. p + 1]);
                    if (std.mem.indexOfScalar(u8, "[], \t\r", code[p]) != null) continue;
                    const from = p;
                    while (p + 1 < code.len and std.mem.indexOfScalar(u8, "[], \t\r", code[p + 1]) == null) p += 1;
                    try words.append(a, code[from .. p + 1]);
                }
            }
            const w = words.items;
            for (w, 0..) |x, k| {
                if (!std.mem.eql(u8, x, "import")) continue;
                // `import X exposing [`, `import X as Y exposing [`
                var i = k + 2;
                if (i + 1 < w.len and std.mem.eql(u8, w[i], "as")) i += 2;
                if (i + 1 >= w.len or !std.mem.eql(u8, w[i], "exposing") or !std.mem.eql(u8, w[i + 1], "[")) continue;
                i += 2;
                while (i < w.len and !std.mem.eql(u8, w[i], "]")) : (i += 1) try out.append(a, w[i]);
            }
        }
        return out.items;
    }

    /// A multi-line string (a line of `\\`) is in the text of `toks`: the lexer does not know it.
    fn hasMultiLine(src: []const u8, toks: []const lex.Tok) bool {
        for (toks) |t| if (t.kind == .op and src[t.start] == '\\') return true;
        return false;
    }

    /// The parameters of the lambda at `toks[0]` (a `|`); the index of the `|` that closes them.
    fn splitParams(a: Allocator, toks: []const lex.Tok, out: *std.ArrayList(ScriptFn.Param)) !?usize {
        var depth: usize = 0;
        var from: usize = 1;
        for (toks[1..], 1..) |t, i| switch (t.kind) {
            .lbrace, .lbrack, .lparen => depth += 1,
            .rbrace, .rbrack, .rparen => depth -= 1,
            .comma, .pipe => if (depth == 0) {
                try out.append(a, .{ .toks = toks[from..i] });
                from = i + 1;
                if (t.kind == .pipe) return i;
            },
            else => {},
        };
        return null;
    }

    /// The parameter types of an annotation's text `T1, T2 -> R`, each null when boink does
    /// not read it. No types when it has no `->`. Null: an effect (`=>`).
    fn annTypes(a: Allocator, text: []const u8) !?[]const ?[]const u8 {
        var ep: u32 = 0;
        const toks = lex.lexAll(a, text, 0, text.len, &ep) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return &.{},
        };
        var out: std.ArrayList(?[]const u8) = .empty;
        if (lex.findTop(toks, 0, .fat_arrow) != null) return null;
        var depth: usize = 0;
        var from: usize = 0;
        for (toks, 0..) |t, i| switch (t.kind) {
            .lbrace, .lbrack, .lparen => depth += 1,
            .rbrace, .rbrack, .rparen => depth -= 1,
            .comma, .op => if (depth == 0) {
                const arrow = t.kind == .op and std.mem.eql(u8, text[t.start..t.end], "->");
                if (t.kind == .op and !arrow) continue;
                if (i == from) return &.{};
                const ty = text[toks[from].start..toks[i - 1].end];
                // A comment in it is not a part of the type.
                try out.append(a, if (std.mem.indexOfScalar(u8, ty, '#') == null) ty else null);
                if (arrow) return out.items;
                from = i + 1;
            },
            else => {},
        };
        return &.{};
    }

    /// The paths that script function `f` reads under its parameter `k`.
    fn paramReads(g: *Gen, f: *ScriptFn, k: usize) E!Reads {
        const p = &f.params[k];
        switch (p.state) {
            .done => return p.reads,
            .busy => return .{ .paths = whole_path, .why = try g.print("cannot follow `{s}`: recursion", .{f.name}) },
            .none => {},
        }
        p.state = .busy;
        p.reads = try g.paramReadsOf(f, p);
        p.state = .done;
        return p.reads;
    }

    fn paramReadsOf(g: *Gen, f: *ScriptFn, p: *const ScriptFn.Param) E!Reads {
        const src = g.src;
        const pt = p.toks;
        const by_pattern: Reads = .{ .paths = whole_path, .why = try g.print("cannot follow `{s}`: pattern", .{f.name}) };
        var out: std.ArrayList([]const []const u8) = .empty;
        if (pt.len == 1 and pt[0].kind == .lower) {
            if (try g.localReads(f, p.text(src), p.ty, &.{}, &out)) |why| return .{ .paths = whole_path, .why = why };
        } else if (pt.len >= 2 and pt[0].kind == .lbrace and pt[pt.len - 1].kind == .rbrace) {
            // `{ a, b: c, .. }`
            const last = pt.len - 1;
            var i: usize = 1;
            while (i < last) {
                if (pt[i].kind == .dotdot) {
                    // `..rest` and `.. as rest` name what is left.
                    if (i + 1 != last and !(i + 2 == last and pt[i + 1].kind == .comma)) return by_pattern;
                    break;
                }
                if (pt[i].kind != .lower) return by_pattern;
                const field = src[pt[i].start..pt[i].end];
                var local = field;
                i += 1;
                if (pt[i].kind == .colon) {
                    if (pt[i + 1].kind != .lower) return by_pattern;
                    local = src[pt[i + 1].start..pt[i + 1].end];
                    i += 2;
                }
                if (i < last) {
                    if (pt[i].kind != .comma) return by_pattern;
                    i += 1;
                }
                const ty = if (p.ty) |t| try g.fieldOfType(t, field) else null;
                if (try g.localReads(f, local, ty, try g.a.dupe([]const u8, &.{field}), &out)) |why| return .{ .paths = whole_path, .why = why };
            }
        } else return by_pattern;
        // No use: whole, as for a parameter boink cannot follow.
        if (out.items.len == 0) return .{ .paths = whole_path, .why = try g.print("`{s}` does not use `{s}`", .{ f.name, p.text(src) }) };
        return .{ .paths = out.items };
    }

    /// Append the paths that the body of `f` reads under its local `name`, after `pre`. The
    /// result: why the local is read in a way boink cannot follow, or null.
    fn localReads(g: *Gen, f: *ScriptFn, name: []const u8, ty: ?[]const u8, pre: []const []const u8, out: *std.ArrayList([]const []const u8)) E!?[]const u8 {
        if (std.mem.eql(u8, name, "_")) return null;
        if (!accounted(f.body, f.uses, name)) return try g.print("cannot follow `{s}`: `{s}` has two meanings in it", .{ f.name, name });
        for (f.uses) |u| if (std.mem.eql(u8, u.name, name)) {
            const r = try g.usePaths(f.body, f.uses, u, .{ .text = ty }, 0);
            for (r.paths) |q| {
                const path = try g.concatPath(pre, q);
                if (path.len == 0) return if (r.why.len > 0) r.why else try g.print("`{s}` uses `{s}` whole at {f}", .{ f.name, name, g.diag.loc(u.start) });
                if (!try g.addPath(out, path)) return try g.print("cannot follow `{s}`: it reads more than {d} paths", .{ f.name, max_paths });
            }
        };
        return null;
    }

    /// The use at token `first` of `c`, with its field chain `path` up to token `next`, is a
    /// whole argument of a call of a script function (`left(model)`, `visible(filter, t)`):
    /// the paths that the function reads under it, after `path`. Null: not such an argument.
    /// `scope_len`: the template names in scope in `c`.
    fn argReads(g: *Gen, c: Code, us: []const lex.Use, first: usize, next: usize, path: []const []const u8, scope_len: usize) E!?Reads {
        if (g.fn_whole) return null;
        const t = c.toks;
        if (first == 0 or next >= t.len) return null;
        if (t[next].kind != .comma and t[next].kind != .rparen) return null;
        if (t[first - 1].kind != .comma and t[first - 1].kind != .lparen) return null;
        var depth: usize = 0;
        var arg: usize = 0;
        var i = first;
        while (i > 0) {
            i -= 1;
            switch (t[i].kind) {
                .rparen, .rbrack, .rbrace => depth += 1,
                .lparen, .lbrack, .lbrace => {
                    if (depth == 0) break;
                    depth -= 1;
                },
                .comma => if (depth == 0) {
                    arg += 1;
                },
                // A lambda before it in the list: the commas of its parameters are not the list's.
                .pipe => if (depth == 0) return null,
                else => {},
            }
        } else return null;
        if (t[i].kind != .lparen or t[i].virtual or i == 0) return null;
        const callee = t[i - 1];
        if (callee.kind != .lower or callee.effect or callee.end != t[i].start) return null;
        // DS4: `T.left(model)`, with `T` the template's own module: an item of `<script module>`.
        const qual = i >= 3 and t[i - 2].kind == .dot and t[i - 3].kind == .upper and t[i - 3].end == t[i - 2].start and t[i - 2].end == callee.start;
        if (qual and !std.mem.eql(u8, c.buf[t[i - 3].start..t[i - 3].end], g.opts.module)) return null;
        // The token before the callee, or before `T` (`X.T.left(model)`).
        const before: usize = if (qual) 4 else 2;
        if (i >= before) {
            // `x |> f(model)`, `x->f(model)`: `model` is the second argument. (`x.f(model)`:
            // `f` is a method, not a free use, below.)
            const b = t[i - before];
            if (qual and b.kind == .dot) return null;
            if (b.kind == .op and (std.mem.eql(u8, c.buf[b.start..b.end], "|>") or std.mem.eql(u8, c.buf[b.start..b.end], "->"))) return null;
        }
        const name = c.buf[callee.start..callee.end];
        // The function around `c`, when `c` is a body of the table.
        const around: ?*ScriptFn = for (g.fns) |*h| {
            if (h.why.len == 0 and h.body.toks.ptr == t.ptr) break h;
        } else null;
        // Which script's `name`: after `T.`, the `<script module>`'s; bare, the `<script>`'s,
        // or the `<script module>`'s where the name resolves to its item (in template code,
        // and in a body of the `<script module>`, whose items see each other bare).
        var module = qual;
        if (!qual) {
            // Another thing of that name: a template name, a parameter of the function around, a
            // local. A local that the scan of free names does not see (`{ f } = r`) is a token
            // of the name with no call on it.
            if (g.resolveIn(name, scope_len)) |k| {
                if (k != .module_item) return null;
                if (around) |h| if (!h.module) return null;
                module = true;
            }
            if (around) |h| for (h.params) |p| for (p.toks) |tk| if (isWord(c.buf, tk, name)) return null;
            for (us) |u| {
                if (u.start == callee.start) break;
            } else return null;
        }
        const f = for (g.fns) |*x| {
            if (x.module == module and std.mem.eql(u8, x.name, name)) break x;
        } else return null;
        for (t, 0..) |tk, k| if (isWord(c.buf, tk, name) and !(k > 0 and t[k - 1].kind == .dot) and !(k + 1 < t.len and t[k + 1].kind == .lparen and t[k + 1].start == tk.end)) return null;
        f.called = true;
        if (f.why.len > 0) return .{ .paths = try g.a.dupe([]const []const u8, &.{path}), .why = try g.print("cannot follow `{s}`: {s}", .{ name, f.why }) };
        if (arg >= f.params.len) return null;
        const r = try g.paramReads(f, arg);
        const o = try g.a.alloc([]const []const u8, r.paths.len);
        for (r.paths, o) |q, *x| x.* = try g.concatPath(path, q);
        return .{ .paths = o, .why = r.why };
    }

    /// The `function` row of `boink explain`: what `f` reads of each parameter.
    fn explainFn(g: *Gen, o: *std.ArrayList(u8), f: *ScriptFn, at: ExplainAt, json: bool, more: bool) E!void {
        const lc = at.lc;
        if (json) {
            try o.print(g.a, "  {{\"file\": \"{s}\", \"line\": {d}, \"col\": {d}, \"kind\": \"function\", \"what\": \"{s}{s}\", ", .{ at.file, lc.line, lc.col, if (f.module) g.arg_names.module else "", f.name });
            if (f.why.len > 0) {
                try o.appendSlice(g.a, "\"why\": ");
                try jsonStr(g.a, o, f.why);
            } else try o.appendSlice(g.a, "\"params\": [");
        } else {
            try o.print(g.a, "{s}:{d}:{d}  function  {s}{s}  ", .{ at.file, lc.line, lc.col, if (f.module) g.arg_names.module else "", f.name });
            if (f.why.len > 0) try o.print(g.a, "not followed ({s})", .{f.why});
        }
        for (if (f.why.len > 0) f.params[0..0] else f.params, 0..) |p, k| {
            const name = try collapse(g.a, p.text(g.src));
            const r = try g.paramReads(f, k);
            var paths: std.ArrayList([]const u8) = .empty;
            const all = for (r.paths) |q| {
                if (q.len == 0) break true;
                const s = try g.joinPath(q[0], q[1..]);
                if (!inList(paths.items, s)) try paths.append(g.a, s);
            } else false;
            if (json) {
                try o.print(g.a, "{s}{{\"name\": ", .{if (k == 0) "" else ", "});
                try jsonStr(g.a, o, name);
                if (all) {
                    try o.appendSlice(g.a, ", \"reads\": null, \"why\": ");
                    try jsonStr(g.a, o, r.why);
                } else for (paths.items, 0..) |s, i| try o.print(g.a, "{s}\"{s}\"", .{ if (i == 0) ", \"reads\": [" else ", ", s });
                try o.appendSlice(g.a, if (all) "}" else "]}");
            } else {
                try o.print(g.a, "{s}{s} reads ", .{ if (k == 0) "" else "; ", name });
                if (all) try o.print(g.a, "all ({s})", .{r.why}) else try o.appendSlice(g.a, try std.mem.join(g.a, " ", paths.items));
            }
        }
        if (json) try o.print(g.a, "{s}, \"len\": {d}}}{s}\n", .{ if (f.why.len > 0) "" else "]", f.name.len, if (more) "," else "" }) else try o.append(g.a, '\n');
    }

    fn bindings(g: *Gen, codes: []const Code, exclude: ?[]const u8) E![]Bound {
        return g.boundIn(codes, g.scope.items.len, exclude);
    }

    fn boundIn(g: *Gen, codes: []const Code, scope_len: usize, exclude: ?[]const u8) E![]Bound {
        var out: std.ArrayList(Bound) = .empty;
        var seen: std.ArrayList(UsesOf) = .empty;
        for (codes) |c| try g.addBound(&out, &seen, c, scope_len, scope_len, exclude);
        // A read that the scan of free names does not see has no path: the name is read whole.
        // Another code of the same hole can have it, as their names are bound together.
        for (out.items) |*o| for (seen.items) |x| if (!accounted(x.c, x.us, o.name)) {
            o.paths = .empty;
            o.why = "";
            try o.paths.append(g.a, &.{});
            break;
        };
        return out.toOwnedSlice(g.a);
    }

    fn itemCall(g: *Gen, id: u32, mv: []const u8) ![]const u8 {
        g.eaches.items[id].used_item = true;
        g.markEnv();
        // An item of a part value reads the value, a parameter of the part's tables (AW6.4).
        if (g.eachPart(id)) |p| return g.print("boink_item_{d}({s}boink_v{d}, boink_env, boink_d)", .{ id, try g.itemSa(id), p });
        return g.print("boink_item_{d}({s}{s}, boink_env, boink_d)", .{ id, try g.itemSa(id), mv });
    }

    /// The lines that bind `bs`. The blocks of the constants with names of their own come first:
    /// Roc warns about a block that binds a name bound before it.
    fn prelude(g: *Gen, bs: []const Bound, mv: []const u8) E![]Buf {
        var out: std.ArrayList(Buf) = .empty;
        g.own_depth += 1;
        defer g.own_depth -= 1;
        for (bs) |b| if (b.own) |own| {
            var line: Buf = .{};
            try line.f(g.a, "boink_c{d}_{s} = ", .{ g.own_depth, b.name });
            try line.buf(g.a, try g.constText(b.kind.const_.code, own, mv));
            try out.append(g.a, line);
        };
        for (bs) |b| {
            if (b.kind == .const_) if (b.kind.const_.pay) |p| {
                g.pays.items[p].used = true;
            };
            var line: Buf = .{};
            try line.f(g.a, "{s} = ", .{b.name});
            switch (b.kind) {
                .field => |fname| try line.s(g.a, try g.fieldGet(mv, fname)),
                .model => try line.s(g.a, mv),
                .item => |id| try line.s(g.a, try g.itemCall(id, mv)),
                .index => |id| try line.s(g.a, try g.eachIdx(id)),
                .selected => |id| {
                    g.eaches.items[id].used_sel = true;
                    g.markEnv();
                    try line.f(g.a, "boink_sel_{d}({s}{s}, boink_env, boink_d)", .{ id, try g.eachSa(id), mv });
                },
                .event => |v| {
                    g.uses_ev[@backingInt(g.table)] = true;
                    if (g.cur_typed) |t| if (t.import.len > 0 and std.mem.eql(u8, v, t.value)) try g.addImport(t.import);
                    try line.s(g.a, if (v.len == 0) "boink_ev" else try std.mem.replaceOwned(u8, g.a, v, "{ev}", "boink_ev"));
                },
                .prop => |name| {
                    g.markProps();
                    g.markEnv();
                    try line.f(g.a, "(boink_props.{s})({s}, boink_env, boink_d)", .{ name, mv });
                },
                .const_ => |c| if (b.own != null)
                    try line.f(g.a, "boink_c{d}_{s}", .{ g.own_depth, b.name })
                else if (g.payPlaced(c))
                    try line.s(g.a, try g.readPlace(.{ .root = .{ .payload = c.pay.? }, .path = &.{} }, mv))
                else
                    try line.code(g.a, c.code, c.code.start, c.code.end),
                .alias => |al| {
                    const p = try g.placeIn(al.root, al.path, al.scope_len) orelse unreachable;
                    try line.s(g.a, try g.readPlace(p, mv));
                },
                .ctx => |each| {
                    g.uses_ctx = true;
                    if (each) |id| {
                        g.eaches.items[id].used_zoom = true;
                        g.markD();
                        try line.f(g.a, "Ctx.zoom(boink_ctx, boink_zoom_{d}, boink_d)", .{id});
                    } else try line.s(g.a, "boink_ctx");
                },
                .part => |p| try line.f(g.a, "boink_v{d}", .{p}),
                .arg => |k| try line.s(g.a, try g.argRead(k, mv)),
                .module_item => |name| try line.f(g.a, "{s}{s}", .{ g.arg_names.module, name }),
                .barrier => unreachable,
            }
            try out.append(g.a, line);
        }
        return out.toOwnedSlice(g.a);
    }

    /// The code of a constant, in a block that binds its names `bs`.
    fn constText(g: *Gen, c: Code, bs: []const Bound, mv: []const u8) E!Buf {
        var blk: Block = .{ .result = try g.codeBuf(c) };
        try blk.lines.appendSlice(g.a, try g.prelude(bs, mv));
        return g.asExpr(blk);
    }

    fn codeBuf(g: *Gen, c: Code) !Buf {
        var b: Buf = .{};
        try b.code(g.a, c, c.start, c.end);
        return b;
    }

    /// `wrap(e)`: `boink_str(e)`, `boink_flag(e)`. In an `{#await}` part, `boink_str(e)` is
    /// the method call (`partStr`).
    fn wrapped(g: *Gen, w: []const u8, c: Code) !Buf {
        if (g.cur_part != null and std.mem.eql(u8, w, "boink_str")) return g.partStr(c);
        if (std.mem.eql(u8, w, "boink_str")) g.used_str = true;
        if (std.mem.eql(u8, w, "boink_flag")) g.used_flag = true;
        var b: Buf = .{};
        try b.f(g.a, "{s}(", .{w});
        try b.copy(g.a, c.buf, c.start, c.end, c.mapped);
        try b.s(g.a, ")");
        return b;
    }

    /// The text of `e` in the tables of an `{#await}` part (AW10, docs/BOINK_TASK_WRITES.md
    /// "AW10 result"): the method call `e.to_str()` (`(e).to_str()` for an expression that is
    /// not a lower-case name or field path), not `boink_str(e)`. The part's tables have no annotation:
    /// the type of the part value is known only where the part is used. There, `roc check`
    /// of nightly 2026-11-15 loses the `to_str` constraint of a `boink_str` call on a field of
    /// an item when the same table also reads another field of that item (`{h.name}` and
    /// `{h.id}`, or `{h.name}` and `h.id == picked`): "missing method to_str". The pinned
    /// 2026-11-30 checks the `boink_str` form too (no errors on a reduced case). The method
    /// call has the same meaning and type-checks on both, so it stays.
    fn partStr(g: *Gen, c: Code) !Buf {
        const t = c.text();
        // A lower-case start: `Red.to_str()` would be a function of a module `Red`.
        const path = t.len > 0 and std.ascii.isLower(t[0]) and for (t) |ch| {
            if (!(std.ascii.isAlphanumeric(ch) or ch == '_' or ch == '.')) break false;
        } else true;
        var b: Buf = .{};
        if (!path) try b.s(g.a, "(");
        try b.copy(g.a, c.buf, c.start, c.end, c.mapped);
        try b.s(g.a, if (path) ".to_str()" else ").to_str()");
        return b;
    }

    fn addArm(g: *Gen, table: *std.ArrayList(Arm), dedup: bool, loc: u32, what: []const u8, lines: []const Buf, result: Buf) E!u32 {
        var key: std.ArrayList(u8) = .empty;
        for (lines) |l| {
            try key.appendSlice(g.a, l.text.items);
            try key.append(g.a, '\n');
        }
        try key.appendSlice(g.a, result.text.items);
        const deps = g.next_deps;
        g.next_deps = ALL_FIELDS;
        const why = g.next_why;
        g.next_why = "";
        // A keys hole sits at its `{#each` with the item already bound: not a point of the template.
        if (g.opts.explain != .none and table != &g.keys) try g.checkScope(loc);
        if (dedup) for (table.items, 0..) |*arm, k| if (std.meta.eql(arm.part, g.cur_part) and std.mem.eql(u8, arm.key, key.items)) {
            try arm.also.append(g.a, loc);
            if (arm.why.len == 0) arm.why = why;
            arm.deps |= deps;
            return @intCast(k);
        };
        try table.append(g.a, .{ .loc = loc, .what = what, .lines = lines, .result = result, .key = key.items, .deps = deps, .why = why, .part = g.cur_part });
        return @intCast(table.items.len - 1);
    }

    /// `boink explain` checks that `scope.scopeAt`, the scope rules the language server uses,
    /// gives at `pos` the template names the generator's own scope has (one set of rules
    /// in two walks, so they must not drift). A difference is a boink bug.
    fn checkScope(g: *Gen, pos: u32) E!void {
        var mine: std.ArrayList([]const u8) = .empty;
        var k = g.scope.items.len;
        while (k > 0) {
            k -= 1;
            const b = g.scope.items[k];
            switch (b.kind) {
                .barrier => break,
                // The hidden item of an each with a pattern (IT1) is no name of the template.
                .item, .index, .selected, .const_, .alias, .part, .arg => if (!inList(mine.items, b.name) and !std.mem.startsWith(u8, b.name, "boink_ei")) try mine.append(g.a, b.name),
                else => {},
            }
        }
        const at = try scopem.scopeAt(g.a, g.src, g.tree, pos);
        var theirs: std.ArrayList([]const u8) = .empty;
        for (at.names) |b| if (!inList(theirs.items, b.name)) try theirs.append(g.a, b.name);
        var same = mine.items.len == theirs.items.len;
        for (mine.items) |n| same = same and inList(theirs.items, n);
        if (!same) return g.fail(pos, "SCOPE CHECK", "boink: two walks of the scope rules disagree here (generator: {s}; scopeAt: {s}). This is a boink bug: please report it.", .{ try std.mem.join(g.a, " ", mine.items), try std.mem.join(g.a, " ", theirs.items) });
    }

    // ---- read and write sets (5.11) ----

    /// The bit of path `path` (`todos`, `todos.done`) in the label table, added on first
    /// use (W3, docs/BOINK_WRITES.md 3.1). Past 64 paths: the bit of its root field
    /// if that has one, else all (coarser, never wrong; the host overlaps paths at a dot).
    /// An index path (`rows#`, IX1) past 64 is all: with its root's bit the hole would miss
    /// the each's index mark, which narrows to the index bit; a hole of all meets any mask.
    fn pathBit(g: *Gen, path: []const u8) E!u64 {
        for (g.paths.items, 0..) |q, k| if (std.mem.eql(u8, q, path)) return @as(u64, 1) << @intCast(k);
        if (g.paths.items.len < 64) {
            try g.paths.append(g.a, path);
            return @as(u64, 1) << @intCast(g.paths.items.len - 1);
        }
        if (path[path.len - 1] == '#') return ALL_FIELDS;
        const root = path[0 .. std.mem.indexOfScalar(u8, path, '.') orelse path.len];
        if (root.len < path.len) {
            for (g.paths.items, 0..) |q, k| if (std.mem.eql(u8, q, root)) return @as(u64, 1) << @intCast(k);
        }
        return ALL_FIELDS;
    }

    /// The report of `boink explain` (W3, docs/BOINK_WRITES.md 3.2): each hole, keys
    /// hole, handler and label scope with its place in the file, by position, and its
    /// labels: what a hole reads, what a handler writes (and its write mode), what a
    /// component or plain view reads and writes at its place. "all" says why.
    fn explainReport(g: *Gen) E![]const u8 {
        const Row = struct { pos: u32, kind: []const u8, what: []const u8, deps: u64, verb: []const u8 = "", note: []const u8 = "", len: u32 = 0, why: []const u8 = "", fun: ?*ScriptFn = null, text: []const u8 = "" };
        var rows: std.ArrayList(Row) = .empty;
        for ([_]struct { []const u8, []const Arm }{ .{ "hole", g.texts.items }, .{ "keys", g.keys.items } }) |tbl| {
            for (tbl[1]) |arm| {
                try rows.append(g.a, .{ .pos = arm.loc, .kind = tbl[0], .what = arm.what, .deps = arm.deps, .note = arm.note, .why = arm.why });
                for (arm.also.items) |at| try rows.append(g.a, .{ .pos = at, .kind = tbl[0], .what = arm.what, .deps = arm.deps, .note = arm.note, .why = arm.why });
            }
        }
        for (g.ex_handlers.items) |h| try rows.append(g.a, .{ .pos = h.pos, .kind = "handler", .what = h.what, .deps = h.deps });
        for (g.ex_leaves.items) |x| try rows.append(g.a, .{ .pos = x.pos, .kind = x.kind, .what = x.what, .deps = x.deps, .len = x.len });
        for (g.ex_scopes.items) |sc| try rows.append(g.a, .{ .pos = sc.pos, .kind = "scope", .what = sc.what, .deps = sc.deps, .verb = sc.verb, .note = sc.note });
        for (g.ex_statics.items) |x| try rows.append(g.a, .{ .pos = x.pos, .kind = "static", .what = x.what, .deps = 0 });
        // PF3: the reporting statements, and the notes at full writes of a stored list.
        for (g.map_sites.items) |x| try rows.append(g.a, .{ .pos = x.pos, .kind = if (x.op == .clear) "note" else @tagName(x.op), .what = x.list, .deps = 0, .text = try g.mapSiteText(x) });
        // FM3: what boink adds to a form bind (its key, `edit`, touch, `aria-invalid`, `name`) and to its `<form>`.
        for (g.ex_forms.items) |x| try rows.append(g.a, .{ .pos = x.pos, .kind = "form", .what = x.what, .deps = x.deps, .verb = if (x.verb.len > 0) x.verb else "writes" });
        for (g.fns) |*f| if (f.called) try rows.append(g.a, .{ .pos = f.pos, .kind = "function", .what = f.name, .deps = 0, .len = @intCast(f.name.len), .fun = f });
        std.mem.sort(Row, rows.items, {}, struct {
            fn lt(_: void, x: Row, y: Row) bool {
                return x.pos < y.pos;
            }
        }.lt);
        const json = g.opts.explain == .json;
        var o: std.ArrayList(u8) = .empty;
        if (json) try o.appendSlice(g.a, "[\n") else if (g.component) try o.print(g.a, "{s}: a {s}: its holes read the paths of its bindable props under the write base of each use, each path under the place of its bind (AW14b, CB1), a prop through the label scope of the use's place (`scope` rows of that file); its handlers write the paths of its bindable props under the same base (AW14).\n", .{ g.sourceName(), if (g.opts.route) |r| try g.print("{s} (a component of the router, RT2)", .{r.word()}) else "component" });
        for (rows.items, 0..) |r, k| {
            const at = g.explainAt(r.pos);
            const lc = at.lc;
            const file = at.file;
            const labels = try g.labelsOf(r.deps);
            const writes = isWriteKind(r.kind);
            const verb = if (r.verb.len > 0) r.verb else if (writes) "writes" else if (std.mem.eql(u8, r.kind, "scope")) "labels" else "reads";
            const why_kind = if (r.verb.len > 0) "hole" else if (writes) "handler" else r.kind;
            if (r.fun) |f| {
                try g.explainFn(&o, f, at, json, k + 1 < rows.items.len);
                continue;
            }
            if (r.text.len > 0) {
                if (json) {
                    try o.print(g.a, "  {{\"file\": \"{s}\", \"line\": {d}, \"col\": {d}, \"kind\": \"{s}\", \"what\": ", .{ file, lc.line, lc.col, r.kind });
                    try jsonStr(g.a, &o, r.what);
                    try o.appendSlice(g.a, ", \"text\": ");
                    try jsonStr(g.a, &o, r.text);
                    try o.appendSlice(g.a, if (k + 1 < rows.items.len) "},\n" else "}\n");
                } else try o.print(g.a, "{s}:{d}:{d}  {s}  {s}  {s}\n", .{ file, lc.line, lc.col, r.kind, r.what, r.text });
                continue;
            }
            const why = if (r.why.len == 0) g.allWhy(why_kind) else if (g.component) try g.print("{s}; it reads the label scope of the use's place", .{r.why}) else r.why;
            if (json) {
                try o.print(g.a, "  {{\"file\": \"{s}\", \"line\": {d}, \"col\": {d}, \"kind\": \"{s}\", \"what\": ", .{ file, lc.line, lc.col, r.kind });
                try jsonStr(g.a, &o, r.what);
                try o.print(g.a, ", \"{s}\": ", .{verb});
                if (r.deps == 0) {
                    try o.appendSlice(g.a, "[]");
                } else if (labels.len == 0) {
                    try o.appendSlice(g.a, "null, \"why\": ");
                    try jsonStr(g.a, &o, why);
                } else {
                    try o.append(g.a, '[');
                    var it = std.mem.splitScalar(u8, labels, ' ');
                    var first = true;
                    while (it.next()) |l| {
                        if (!first) try o.appendSlice(g.a, ", ");
                        first = false;
                        try jsonStr(g.a, &o, l);
                    }
                    try o.append(g.a, ']');
                }
                if (r.note.len > 0) {
                    try o.appendSlice(g.a, ", \"note\": ");
                    try jsonStr(g.a, &o, r.note);
                }
                if (r.len > 0) try o.print(g.a, ", \"len\": {d}", .{r.len});
                try o.appendSlice(g.a, if (k + 1 < rows.items.len) "},\n" else "}\n");
            } else {
                // `arm 0  writes ...`, `rest  writes ...` (BOINK_RUN_WRITES 3.2).
                if (std.mem.eql(u8, r.kind, "arm"))
                    try o.print(g.a, "{s}:{d}:{d}  arm {s}  {s} ", .{ file, lc.line, lc.col, r.what, verb })
                else if (r.what.len == 0)
                    try o.print(g.a, "{s}:{d}:{d}  {s}  {s} ", .{ file, lc.line, lc.col, r.kind, verb })
                else
                    try o.print(g.a, "{s}:{d}:{d}  {s}  {s}  {s} ", .{ file, lc.line, lc.col, r.kind, r.what, verb });
                if (r.deps == 0) {
                    try o.appendSlice(g.a, "nothing");
                } else if (labels.len == 0) try o.print(g.a, "all ({s})", .{why}) else try o.appendSlice(g.a, labels);
                if (r.note.len > 0) try o.print(g.a, " ({s})", .{r.note});
                try o.append(g.a, '\n');
            }
        }
        if (json) try o.appendSlice(g.a, "]\n");
        return o.items;
    }

    /// A row of a write set: a handler, a leaf of its body, a run.
    fn isWriteKind(kind: []const u8) bool {
        return std.mem.eql(u8, kind, "handler") or std.mem.eql(u8, kind, "write") or std.mem.eql(u8, kind, "arm") or std.mem.eql(u8, kind, "rest") or std.mem.eql(u8, kind, "writer");
    }

    /// Why a set is all.
    fn allWhy(g: *Gen, kind: []const u8) []const u8 {
        if (g.component) {
            // AW14b: a hole names the paths of its binds; one that reads all reads the use's scope.
            if (std.mem.eql(u8, kind, "hole")) return "in a component: it reads a prop or an index; it reads the label scope of the use's place";
            if (std.mem.eql(u8, kind, "keys")) return "in a component: the keys read the label scope of the use's place";
            return "in a component; its place gives its labels where it is used";
        }
        if (std.mem.eql(u8, kind, "handler")) return "it writes `model`, or a place boink cannot follow";
        if (std.mem.eql(u8, kind, "scope")) return "no place (no `bind:`, `at`), or a prop that reads `model`";
        return "it reads all of `model`, a prop, or a value boink cannot follow";
    }

    /// The paths of the bits of `mask`, split by a space: the labels of a label scope. "":
    /// all (a bit past the table, or no bit).
    fn labelsOf(g: *Gen, mask: u64) E![]const u8 {
        if (mask == ALL_FIELDS or mask == 0) return "";
        var o: std.ArrayList(u8) = .empty;
        var x = mask;
        while (x != 0) : (x &= x - 1) {
            const k = @ctz(x);
            if (k >= g.paths.items.len) return "";
            if (o.items.len > 0) try o.append(g.a, ' ');
            try o.appendSlice(g.a, g.paths.items[k]);
        }
        return o.items;
    }

    fn fieldBit(g: *Gen, name: []const u8) E!u64 {
        if (!g.isField(name)) return ALL_FIELDS;
        return g.pathBit(name);
    }

    /// `base.a.b` for segments `a`, `b`.
    fn joinPath(g: *Gen, base: []const u8, segs: []const []const u8) E![]const u8 {
        if (segs.len == 0) return base;
        var o: std.ArrayList(u8) = .empty;
        try o.appendSlice(g.a, base);
        for (segs) |seg| try o.print(g.a, ".{s}", .{seg});
        return o.items;
    }

    /// The path of a place: its root field and path, or the path of its item's list (all
    /// items are one path, `todos.done`) and the item's path; null: the model (all).
    fn placePath(g: *Gen, p: Place) E!?[]const u8 {
        return switch (p.root) {
            .field => |f| try g.joinPath(f, p.path),
            .item => |k| if (try g.placePath(g.eaches.items[k].src)) |list| try g.joinPath(list, p.path) else null,
            // The label of a payload: the path of the match value, the tag, the argument.
            .payload => |k| if (try g.placePath(g.pays.items[k].place.?)) |base| try g.joinPath(try g.joinPath(base, g.pays.items[k].tags), p.path) else null,
            .model, .part, .arg, .iter => null,
        };
    }

    // ---- reporting maps (PF3, docs/TEMPLATES_DESIGN.md 4.5) ----

    fn noRead(_: *anyopaque, _: []const u8) ?[]const u8 {
        return null;
    }

    /// The type walk (typewalk.zig) over the script's own types: its aliases and its nominal
    /// names. A type of another module is a leaf: gen reads no file.
    fn typeWalk(g: *Gen) E!typewalk.Walker {
        if (g.script_mod == null) {
            const m = try g.a.create(typewalk.Mod);
            m.* = try typewalk.scanMod(g.a, g.opts.file, g.script_text, "");
            g.script_mod = m;
        }
        return .{ .a = g.a, .loader = .{ .ctx = @ptrCast(g), .read = noRead } };
    }

    /// The item type of root field `list` (`Row` of `rows : List(Row)`), or null.
    fn itemTypeOf(g: *Gen, w: *typewalk.Walker, list: []const u8) ?typewalk.TypeRef {
        const ft = g.fieldType(list) orelse return null;
        return w.itemType(.{ .text = ft, .mod = g.script_mod.? });
    }

    fn isFloatType(text: []const u8) bool {
        const t = std.mem.trim(u8, text, " \t\r\n");
        return std.mem.eql(u8, t, "F32") or std.mem.eql(u8, t, "F64");
    }

    /// The parts of a tuple type `(A, B)` or the tags of a closed tag union `[A, B(C)]`
    /// (`tags`), null for another text or an open union.
    fn typeParts(g: *Gen, text: []const u8, tags: bool) E!?[]const []const u8 {
        const t = std.mem.trim(u8, text, " \t\r\n");
        const open: u8, const close: u8 = if (tags) .{ '[', ']' } else .{ '(', ')' };
        if (t.len < 2 or t[0] != open or t[t.len - 1] != close) return null;
        var out: std.ArrayList([]const u8) = .empty;
        var it = typewalk.TopSplit{ .text = t[1 .. t.len - 1] };
        while (it.next()) |p| {
            if (std.mem.startsWith(u8, p, "..")) return null;
            try out.append(g.a, p);
        }
        return out.items;
    }

    /// The payload types of the tags of a closed tag union, or null.
    fn tagPayloads(g: *Gen, text: []const u8) E!?[]const []const u8 {
        const tags = try g.typeParts(text, true) orelse return null;
        var out: std.ArrayList([]const u8) = .empty;
        for (tags) |tg| {
            const p = std.mem.indexOfScalar(u8, tg, '(') orelse continue;
            if (tg[tg.len - 1] != ')') return null;
            var it = typewalk.TopSplit{ .text = tg[p + 1 .. tg.len - 1] };
            while (it.next()) |x| try out.append(g.a, x);
        }
        return out.items;
    }

    /// A value of type `t` holds an `F32` or `F64`.
    fn hasFloat(g: *Gen, w: *typewalk.Walker, t: typewalk.TypeRef, depth: u32) E!bool {
        if (depth > 16) return true;
        switch (w.shape(t)) {
            .scalar => |s| return isFloatType(s),
            .record => |r| {
                for (r.fields) |f| if (try g.hasFloat(w, .{ .text = f.field.ty, .mod = f.mod }, depth + 1)) return true;
                return false;
            },
            .list => |it| return g.hasFloat(w, it, depth + 1),
            .leaf => |l| {
                const parts = switch (l.why) {
                    .tags => try g.tagPayloads(l.text),
                    .tuple => try g.typeParts(l.text, false),
                    else => return false,
                } orelse return false;
                for (parts) |p| if (try g.hasFloat(w, .{ .text = p, .mod = l.mod orelse t.mod }, depth + 1)) return true;
                return false;
            },
        }
    }

    /// Why a reporting map cannot compare values of type `t` (PF3), or null: scalars, `Str`,
    /// and closed records, tuples, tag unions and lists of such types. A float compares by its
    /// bits (`0.0` and `-0.0` differ), so it may not be in a list, a tag or an optional
    /// field, which compare with `==`. A nominal or opaque type, a type variable, a function,
    /// or a type of another module: not comparable.
    fn whyNotComparable(g: *Gen, w: *typewalk.Walker, t: typewalk.TypeRef, depth: u32) E!?[]const u8 {
        if (depth > 16) return typewalk.Why.too_deep.text();
        switch (w.shape(t)) {
            .scalar => return null,
            .record => |r| {
                if (r.open) return typewalk.Why.open_record.text();
                for (r.fields) |f| {
                    const ft: typewalk.TypeRef = .{ .text = f.field.ty, .mod = f.mod };
                    if (try g.whyNotComparable(w, ft, depth + 1)) |why| return try g.print("field `{s}`: {s}", .{ f.field.name, why });
                    if (f.optional and try g.hasFloat(w, ft, depth + 1)) return try g.print("field `{s}`: an optional float", .{f.field.name});
                }
                return null;
            },
            .list => |it| {
                if (try g.whyNotComparable(w, it, depth + 1)) |why| return why;
                if (try g.hasFloat(w, it, depth + 1)) return "a list that holds floats";
                return null;
            },
            .leaf => |l| {
                const parts = switch (l.why) {
                    .tags => try g.tagPayloads(l.text) orelse return "an open tag union",
                    .tuple => try g.typeParts(l.text, false) orelse return typewalk.Why.bad.text(),
                    else => return l.why.text(),
                };
                for (parts) |p| {
                    const pt: typewalk.TypeRef = .{ .text = p, .mod = l.mod orelse t.mod };
                    if (try g.whyNotComparable(w, pt, depth + 1)) |why| return why;
                    if (l.why == .tags and try g.hasFloat(w, pt, depth + 1)) return "a tag that holds floats";
                }
                return null;
            },
        }
    }

    /// Why `xs = xs.map(f)` on root field `list` is a plain write (PF3), or null: it reports.
    fn mapWhy(g: *Gen, list: []const u8) E!?[]const u8 {
        var w = try g.typeWalk();
        const it = g.itemTypeOf(&w, list) orelse return "boink cannot read the item type of the list";
        if (try g.whyNotComparable(&w, it, 0)) |why| return try g.print("the item type `{s}` is not comparable ({s})", .{ std.mem.trim(u8, it.text, " \t\r\n"), why });
        return null;
    }

    /// An entry of the field table of a reporting map: the path from the item, its type,
    /// and whether its last field is optional (`.?f`).
    const FieldEntry = struct { path: []const []const u8, ty: typewalk.TypeRef, opt: bool };

    /// The most entries of a field table: a `patch` mask has at most 18 digits (the engine's MAXF).
    const max_map_entries = 58;

    /// The field table of the reporting maps of root field `list` (PF3, docs/BOINK_WRITES.md
    /// 3.4): the key fields of its stored eaches, then the item paths their nodes read
    /// (`item_reads`), each at its depth, cut at a list (an inner list compares whole) and at
    /// an optional field. Bit k of a `patch` mask is entry k, in `boink_same_<list>` and on the
    /// stored marks alike. Past 58 entries: one entry, the whole item.
    fn mapTable(g: *Gen, list: []const u8) E![]const FieldEntry {
        var w = try g.typeWalk();
        const item = g.itemTypeOf(&w, list).?;
        var paths: std.ArrayList([]const []const u8) = .empty;
        for (g.eaches.items) |e| {
            if (!g.isStoredEach(e) or !std.mem.eql(u8, e.src.root.field, list)) continue;
            if (e.key_whole) try paths.append(g.a, &.{});
            for (e.key_item.items) |f| try paths.append(g.a, try g.a.dupe([]const u8, &.{f}));
        }
        for (g.item_reads.items) |r| if (std.mem.eql(u8, r.list, list)) try paths.append(g.a, r.path);
        var out: std.ArrayList(FieldEntry) = .empty;
        for (paths.items) |path| {
            var t = item;
            var n: usize = 0;
            var opt = false;
            while (n < path.len) {
                const r = switch (w.shape(t)) {
                    .record => |r| r,
                    else => break,
                };
                const f = for (r.fields) |f| {
                    if (std.mem.eql(u8, f.field.name, path[n])) break f;
                } else break;
                n += 1;
                t = .{ .text = f.field.ty, .mod = f.mod };
                if (f.optional) {
                    opt = true;
                    break;
                }
                if (w.shape(t) == .list) break;
            }
            const cut = path[0..n];
            for (out.items) |e| {
                if (segsEql(e.path, cut)) break;
            } else try out.append(g.a, .{ .path = cut, .ty = t, .opt = opt });
        }
        if (out.items.len > max_map_entries) return g.a.dupe(FieldEntry, &.{.{ .path = &.{}, .ty = item, .opt = false }});
        return out.items;
    }

    /// `x.a.b` (`x.a.?b` when the last field is optional).
    fn entryRead(g: *Gen, x: []const u8, e: FieldEntry) E![]const u8 {
        var o: std.ArrayList(u8) = .empty;
        try o.appendSlice(g.a, x);
        for (e.path, 0..) |seg, k| try o.print(g.a, "{s}{s}", .{ if (e.opt and k + 1 == e.path.len) ".?" else ".", seg });
        return o.items;
    }

    /// The Roc test that `x` and `y` of type `t` are equal: `==`, except that a float
    /// compares by its bits, in a record or a tuple field by field.
    fn eqText(g: *Gen, w: *typewalk.Walker, t: typewalk.TypeRef, x: []const u8, y: []const u8, depth: u32) E![]const u8 {
        if (!try g.hasFloat(w, t, depth)) return g.print("{s} == {s}", .{ x, y });
        var parts: std.ArrayList([]const u8) = .empty;
        switch (w.shape(t)) {
            .scalar => return g.print("{s}.to_bits() == {s}.to_bits()", .{ x, y }),
            .record => |r| for (r.fields) |f| {
                const dot = if (f.optional) ".?" else ".";
                try parts.append(g.a, try g.eqText(w, .{ .text = f.field.ty, .mod = f.mod }, try g.print("{s}{s}{s}", .{ x, dot, f.field.name }), try g.print("{s}{s}{s}", .{ y, dot, f.field.name }), depth + 1));
            },
            .leaf => |l| for (try g.typeParts(l.text, false) orelse &.{}, 0..) |p, k| {
                try parts.append(g.a, try g.eqText(w, .{ .text = p, .mod = l.mod orelse t.mod }, try g.print("{s}.{d}", .{ x, k }), try g.print("{s}.{d}", .{ y, k }), depth + 1));
            },
            // A list or a tag union with floats is not comparable (`whyNotComparable`).
            .list => unreachable,
        }
        var o: std.ArrayList(u8) = .empty;
        for (parts.items, 0..) |p, k| try o.print(g.a, "{s}({s})", .{ if (k == 0) "" else " and ", p });
        return o.items;
    }

    /// `boink_same_<list>` (PF3): the mask of the field table entries in which two items
    /// differ, 0 when they are equal in each.
    fn emitSame(g: *Gen, o: *Out, list: []const u8) E!void {
        const a = g.a;
        var w = try g.typeWalk();
        const item = std.mem.trim(u8, g.itemTypeOf(&w, list).?.text, " \t\r\n");
        const entries = try g.mapTable(list);
        try o.ln(a, 0, try g.print("boink_same_{s} : {s}, {s} -> U64", .{ list, item, item }));
        if (entries.len == 0) {
            // No node reads an item: no change is seen.
            try o.ln(a, 0, try g.print("boink_same_{s} = |_, _| 0", .{list}));
            return;
        }
        var tests: std.ArrayList([]const u8) = .empty;
        for (entries) |e| try tests.append(a, try g.eqText(&w, e.ty, try g.entryRead("boink_x", e), try g.entryRead("boink_y", e), 0));
        if (entries.len == 1) {
            try o.ln(a, 0, try g.print("boink_same_{s} = |boink_x, boink_y| if ({s}) 0 else 1", .{ list, tests.items[0] }));
            return;
        }
        try o.ln(a, 0, try g.print("boink_same_{s} = |boink_x, boink_y| {{", .{list}));
        var join: std.ArrayList(u8) = .empty;
        for (tests.items, 0..) |t, k| {
            try o.ln(a, 1, try g.print("boink_f{d} = if ({s}) 0.U64 else {d}", .{ k, t, @as(u64, 1) << @intCast(k) }));
            if (k == 0) try join.appendSlice(a, "boink_f0") else try join.print(a, ".bitwise_or(boink_f{d})", .{k});
        }
        try o.ln(a, 1, join.items);
        try o.ln(a, 0, "}");
    }

    /// The labels of the stored mark of a stored each over `list` (W5), with the field table
    /// of the list's reporting maps after `=` (PF3: `= rows.id rows[].label`): an entry that
    /// a key of the list's stored eaches reads, or the whole item, is its plain path, so that
    /// the host reconciles in full when it changed; any other is an item label, which keeps
    /// the list (`fieldsWake`).
    fn storedLabels(g: *Gen, list: []const u8) E![]const u8 {
        if (list.len == 0 or !inList(g.map_fields.items, list)) return "=";
        var o: std.ArrayList(u8) = .empty;
        try o.append(g.a, '=');
        for (try g.mapTable(list)) |e| {
            var plain = e.path.len == 0;
            for (g.eaches.items) |info| {
                if (!g.isStoredEach(info) or !std.mem.eql(u8, info.src.root.field, list)) continue;
                if (info.key_whole or (e.path.len > 0 and inList(info.key_item.items, e.path[0]))) plain = true;
            }
            try o.print(g.a, " {s}{s}", .{ list, if (plain) "" else "[]" });
            for (e.path) |seg| try o.print(g.a, ".{s}", .{seg});
        }
        return o.items;
    }

    /// `boink explain` (PF3): the rows of the `map`, `map_with_index`, `keep_if` and
    /// `drop_if` statements of a root handler on a list that a stored each shows, and a note
    /// at a write of such a list (or of `model`) that is not an edit statement.
    fn noteMaps(g: *Gen, body: *const Body, edits: []const []const u8) E!void {
        if (g.opts.explain == .none or g.component or g.each_stack.items.len > 0 or g.stored_fields.items.len == 0) return;
        for (body.leaves) |lf| switch (lf.kind) {
            .write => |w| {
                const t = w.target;
                if (t.path.len != 0) continue;
                const r = g.resolve(t.root) orelse continue;
                if (r != .field or !inList(g.stored_fields.items, t.root)) continue;
                const ef = try g.editForm(w);
                const named = mapOpOf(w);
                if (ef == null and named == null) {
                    try g.map_sites.append(g.a, .{ .pos = lf.pos, .list = t.root, .op = .clear, .why = try g.print("a full write of `{s}`: its eaches refresh in full; write `{s} = {s}.map(...)` to refresh only the changed items", .{ t.root, t.root, t.root }) });
                    continue;
                }
                const op = if (ef) |e| e.op else named.?;
                if (op != .map and op != .map_with_index and op != .keep_if and op != .drop_if) continue;
                const why: []const u8 = if (ef == null)
                    (if (try g.usesName(w.rhs.sub(w.rhs.toks[4 .. w.rhs.toks.len - 1]), t.root)) try g.print("a plain write: its function reads `{s}`, which the statement writes in place", .{t.root}) else "a plain write: boink does not read its argument as one function")
                else if (inList(edits, t.root))
                    ""
                else if ((op == .map or op == .map_with_index) and try g.mapWhy(t.root) != null)
                    try g.print("a plain write: {s}", .{(try g.mapWhy(t.root)).?})
                else
                    "a plain write: the handler writes the list in another way too, or writes `model`, or reports on another list (one list a handler)";
                try g.map_sites.append(g.a, .{ .pos = lf.pos, .list = t.root, .op = op, .why = why });
            },
            .model => try g.map_sites.append(g.a, .{ .pos = lf.pos, .list = "model", .op = .clear, .why = try g.print("a full write of `model`: the eaches over {s} refresh in full; write `{s} = {s}.map(...)` to refresh only the changed items", .{ try std.mem.join(g.a, ", ", g.stored_fields.items), g.stored_fields.items[0], g.stored_fields.items[0] }) }),
            else => {},
        };
    }

    /// The reporting op `xs = xs.<op>(...)` names, also when its arguments read `xs`.
    fn mapOpOf(w: Write) ?EditOp {
        const toks = w.rhs.toks;
        const buf = w.rhs.buf;
        if (toks.len < 4 or toks[1].kind != .dot or toks[2].kind != .lower or toks[3].kind != .lparen) return null;
        if (!std.mem.eql(u8, buf[toks[0].start..toks[0].end], w.target.root)) return null;
        const op = std.meta.stringToEnum(EditOp, buf[toks[2].start..toks[2].end]) orelse return null;
        return switch (op) {
            .map, .map_with_index, .keep_if, .drop_if => op,
            else => null,
        };
    }

    /// The text of a `boink explain` row of a map site.
    fn mapSiteText(g: *Gen, s: MapSite) E![]const u8 {
        if (s.why.len > 0) return s.why;
        if (s.op == .keep_if or s.op == .drop_if) return "reports the removed items (`remove`, or `keep` when fewer stay)";
        var o: std.ArrayList(u8) = .empty;
        try o.appendSlice(g.a, "reports the changed items (`patch`), compares");
        for (try g.mapTable(s.list)) |e| {
            try o.print(g.a, " {s}", .{s.list});
            for (e.path) |seg| try o.print(g.a, ".{s}", .{seg});
            if (e.path.len == 0) try o.appendSlice(g.a, " (the whole item)");
        }
        return o.items;
    }

    /// The bit of a place's path (W3: the path at its depth, not its root field).
    fn placeBits(g: *Gen, p: Place) E!u64 {
        // A part value is constant in its part (AW6.4): no write changes it.
        if (g.placePart(p) != null) return 0;
        // IT1: an iterated list and its items change with what its source reads.
        if (g.placeIter(p)) |k| return try g.boundBits(g.eaches.items[k].iter_b);
        if (g.argOf(p)) |k| return try g.argBits(k);
        if (p.root == .item) try g.itemRead(p);
        return if (try g.placePath(p)) |path| g.pathBit(path) else ALL_FIELDS;
    }

    /// PF3: a read of item place `p` where the outermost each is a stored each over a root
    /// field: its path from that list's item joins `item_reads` (a read in an inner list's
    /// items is a read of that inner list, whose path ends the path). Every read set of a
    /// node in the items comes through here (holes, attributes, keys of inner eaches, await
    /// keys, component props), so the compare of a reporting map and the read sets agree.
    fn itemRead(g: *Gen, p: Place) E!void {
        if (g.in_write_bits) return;
        var path = p.path;
        var k = p.root.item;
        while (true) {
            const info = g.eaches.items[k];
            switch (info.src.root) {
                .item => |k2| {
                    path = info.src.path;
                    k = k2;
                },
                .field => |f| {
                    if (!g.isStoredEach(info)) return;
                    for (g.item_reads.items) |r| if (std.mem.eql(u8, r.list, f) and segsEql(r.path, path)) return;
                    return g.item_reads.append(g.a, .{ .list = f, .path = path });
                },
                else => return,
            }
        }
    }

    /// The bits of a place that a handler writes: `placeBits` that adds no item read (`itemRead`).
    fn writeBits(g: *Gen, p: Place) E!u64 {
        const saved = g.in_write_bits;
        g.in_write_bits = true;
        defer g.in_write_bits = saved;
        return g.placeBits(p);
    }

    /// The lists around the current node: an item reads with the env, which changes only when they do.
    /// The keys, `select=`, `each_with`, `{:else}`, `{@render}` and component props use it.
    /// A hole does not (`readSet`, AW13): it reads its bound paths alone.
    /// In a `{:then}` or `{:catch}` part (AW12), only the lists of the eaches in the part: the
    /// part is in the block of the item around its await, and that block moves and drops with
    /// the item. A part's node reads that item only by its paths (`boundBits`, `rows.n`); a
    /// whole item reads its list (`rows`), so a write of the list calls it.
    /// Not the list of an each whose index `bs` binds (IX1): the index path (`rows#`) is that
    /// node's read of the env entry, and the each's index mark refreshes it when the items shift.
    fn enclosingBits(g: *Gen, bs: []const Bound) E!u64 {
        const from: usize = if (g.cur_part) |p| g.parts.items[p].each_base else 0;
        var m: u64 = 0;
        each: for (g.each_stack.items[from..]) |id| {
            for (bs) |b| if (b.kind == .index and b.kind.index == id) continue :each;
            m |= try g.placeBits(g.eaches.items[id].src);
        }
        return m;
    }

    /// The read bits of the index of each `id` (IX1): its index path (`rows#`, `rows.tags#`).
    /// 0 over a part value: a constant list never shifts. Over a list in a slot argument,
    /// its own path (`argIndexPath`), which no write overlaps: the keys of the each read the
    /// argument (C6), and only the index pass of an item that moved calls its index holes,
    /// so that pass calls no hole that reads the argument alone (F2). 0 when the argument
    /// reads nothing: the list is constant. All when the list has no path (a component
    /// reads through its scope).
    fn indexBits(g: *Gen, id: u32) E!u64 {
        const src = g.eaches.items[id].src;
        if (g.placePart(src) != null) return 0;
        // IT1: the positions of an iterated list shift with any change of its source.
        if (g.placeIter(src) != null) return ALL_FIELDS;
        if (g.argOf(src)) |k| {
            if (try g.argBits(k) == 0) return 0;
            // From the root in a component too: a relative label joins to the write base,
            // and a write of the base overlaps every path under it.
            return g.pathBit(try g.print("{s}{s}#", .{ if (g.component) "/" else "", try g.argIndexPath(src) }));
        }
        if (g.component) return ALL_FIELDS;
        const path = (try g.placePath(src)) orelse return ALL_FIELDS;
        return g.pathBit(try g.print("{s}#", .{path}));
    }

    /// The index path of the list at `p` in a slot argument, without its `#`: the name of
    /// the argument, `@`, the number of its content, then the path in it (`item@0.tags`).
    /// No Roc name has `@`, so no model path is equal to it or is its prefix at a dot.
    fn argIndexPath(g: *Gen, p: Place) E![]const u8 {
        const base = switch (p.root) {
            .arg => |k| try g.print("{s}@{d}", .{ g.args.items[k].name, g.args.items[k].c }),
            .item => |k| try g.argIndexPath(g.eaches.items[k].src),
            else => unreachable,
        };
        return g.joinPath(base, p.path);
    }

    /// A node reads the index of each `id` (IX1): that each gets the index mark, and every
    /// each between it and the node gets `^` (their items hold the node).
    fn indexRead(g: *Gen, id: u32) E!u64 {
        g.eaches.items[id].ix_self = true;
        const st = g.each_stack.items;
        if (std.mem.lastIndexOfScalar(u32, st, id)) |at| for (st[at + 1 ..]) |k| {
            g.eaches.items[k].ix_outer = true;
        };
        return g.indexBits(id);
    }

    /// The labels of the index mark of each `id` (IX1), "" for none: `#`, then its index
    /// path when its items read its index (`/rows#`; `/` for all), then `^` when they read
    /// the index of an each around it.
    fn indexMark(g: *Gen, id: u32) E![]const u8 {
        const info = g.eaches.items[id];
        const bits = if (info.ix_self) try g.indexBits(id) else 0;
        if (bits == 0 and !info.ix_outer) return "";
        var o: std.ArrayList(u8) = .empty;
        try o.append(g.a, '#');
        if (bits != 0) {
            // Each label from the root; in a component the one label is that of a list in a
            // slot argument, which has its `/` (`indexBits`). No label: all.
            var it = std.mem.tokenizeScalar(u8, try g.labelsOf(bits), ' ');
            if (it.peek() == null) try o.appendSlice(g.a, " /");
            while (it.next()) |l| try o.print(g.a, " {s}{s}", .{ if (g.component) "" else "/", l });
        }
        if (info.ix_outer) try o.appendSlice(g.a, " ^");
        return o.items;
    }

    /// The read bits of bindings: each path a use reads, at its depth (W3).
    fn boundBits(g: *Gen, bs: []const Bound) E!u64 {
        var m: u64 = 0;
        for (bs) |b| {
            if (b.own) |own| m |= try g.boundBits(own);
            const paths = if (b.paths.items.len > 0) b.paths.items else &[_][]const []const u8{&.{}};
            for (paths) |q| m |= switch (b.kind) {
                .field => |f| try g.placeBits(.{ .root = .{ .field = f }, .path = q }),
                // `model.f...` names a field; `model` alone is all.
                .model => if (q.len > 0 and g.isField(q[0])) try g.placeBits(.{ .root = .{ .field = q[0] }, .path = q[1..] }) else ALL_FIELDS,
                .prop => ALL_FIELDS,
                .item => |id| try g.placeBits(.{ .root = .{ .item = id }, .path = q }),
                .index => |id| try g.indexRead(id),
                .selected => |id| (try g.placeBits(g.eaches.items[id].src)) | (try g.placeBits(g.eaches.items[id].sel.?)),
                .alias => |al| if (try g.placeIn(al.root, try g.concatPath(al.path, q), al.scope_len)) |pl| try g.placeBits(pl) else ALL_FIELDS,
                // A payload name reads its label (`quote.Loaded.1`, JF5).
                .const_ => |c| if (g.payPlaced(c)) try g.placeBits(.{ .root = .{ .payload = c.pay.? }, .path = q }) else 0,
                // A constant's own reads are in the list, or in its `own` (`addBound`).
                // A part's value is constant in its table (AW3).
                // A `<script module>` item is a constant of the module (DS4): the arguments of
                // a call of it carry the reads.
                .event, .ctx, .part, .module_item, .barrier => 0,
                .arg => |k| try g.argBits(k),
            };
        }
        return m;
    }

    /// The read set of a hole with bindings `bs` here.
    /// AW13: an item hole reads its bound paths alone (`rows.n`, not `rows rows.n`), in the
    /// view lowering and on the op list. The env index changes only with the list's
    /// structure, and the keyed reconcile keeps the item behind it; a write that changes a
    /// field overlaps its path.
    /// In a component (AW14b) the paths of its bindable props are relative (`n`, `tags`:
    /// `g.fields` are its `Binds`, CB1); the engine joins each to the place of its bind in
    /// the use's write base (rule R). A prop and an index read are all: the use's scope
    /// (`boundBits`).
    fn readSet(g: *Gen, bs: []const Bound) E!u64 {
        return g.boundBits(bs);
    }

    /// The write set of a handler: the root fields of the places it writes.
    fn writeSet(g: *Gen, leaves: []const Leaf) E!u64 {
        var w: Written = .{};
        try g.written(leaves, &w);
        if (w.all) return if (g.component) g.bindBits() else ALL_FIELDS;
        var m: u64 = 0;
        for (w.places.items) |p| m |= if (try g.itemLabel(p)) |l| try g.pathBit(l) else try g.writeBits(p);
        if (w.select) {
            const id = g.each_stack.items[g.each_stack.items.len - 1];
            m |= try g.writeBits(g.eaches.items[id].sel.?);
        }
        return m;
    }

    /// The bits of every bindable prop of a component (CB1): a write it cannot follow writes
    /// them all. A component with no `Binds` has none: ALL_FIELDS, so `compEvent` gives null
    /// and its handler's event stays unlabelled.
    fn bindBits(g: *Gen) E!u64 {
        var m: u64 = 0;
        for (g.fields) |fl| m |= try g.fieldBit(fl.name);
        return if (m == 0) ALL_FIELDS else m;
    }

    /// The write base of a use (AW14 D2), named (CB1): a token `name:path` for each bind,
    /// with the path of its place, `/rows[].c` (an exact item label) or `/rows.c`; in a
    /// component a path relative to its own base (`x:tally.count`), which the engine joins
    /// to the base around it. null: no bind, or a place with no path (its handlers' relative
    /// labels then join to the label scope, wider).
    fn compBase(g: *Gen, binds: []const CompBind) E!?[]const u8 {
        if (binds.len == 0) return null;
        var o: std.ArrayList(u8) = .empty;
        for (binds, 0..) |b, k| {
            const path = (try g.itemLabel(b.place)) orelse (try g.placePath(b.place)) orelse return null;
            try o.print(g.a, "{s}{s}:{s}{s}", .{ if (k == 0) "" else " ", b.name, if (g.component) "" else "/", path });
        }
        return o.items;
    }

    /// The item label of a write through an item binding (W6, docs/BOINK_WRITES.md
    /// 3.7): `t.f = e` in `{#each xs as t (key)}` writes `xs[].f`, which keeps the list,
    /// when `f` is not a field the key reads; nested, `xs[].ys[].f`. null (the plain path):
    /// a write of the whole item, of a key field, or through a derived list (`keep_if`).
    /// IL1: also null when an each with the stored mark (`markedEach`) has a key that reads a
    /// path that overlaps the written one: its keys are called only for a write of its list's path.
    fn itemLabel(g: *Gen, p: Place) E!?[]const u8 {
        if (p.root != .item or p.path.len == 0) return null;
        const w = (try g.placePath(p)) orelse return null;
        for (g.eaches.items) |e| {
            if (!g.markedEach(e)) continue;
            const list = (try g.placePath(e.src)) orelse continue;
            if (e.key_whole and overlap(w, list)) return null;
            for (e.key_item.items) |f| if (overlap(w, try g.joinPath(list, &.{f}))) return null;
        }
        return g.itemPathOf(p.root.item, p.path);
    }

    /// `list[]` of each `k` then `.tail`, or null when the label would not be exact.
    fn itemPathOf(g: *Gen, k: u32, tail: []const []const u8) E!?[]const u8 {
        const info = g.eaches.items[k];
        if (info.keep != null or info.key_whole or tail.len == 0 or inList(info.key_item.items, tail[0])) return null;
        const base = switch (info.src.root) {
            .field => |f| try g.joinPath(f, info.src.path),
            .item => |k2| (try g.itemPathOf(k2, info.src.path)) orelse return null,
            .payload => (try g.placePath(info.src)) orelse return null,
            .model, .part, .arg, .iter => return null,
        };
        return try g.joinPath(try g.print("{s}[]", .{base}), tail);
    }

    /// The prelude `lines` and `boink_keep = f`, the filter of a derived index list.
    fn withKeep(g: *Gen, lines: []Buf, pc: Code) E![]Buf {
        var out: std.ArrayList(Buf) = .empty;
        try out.appendSlice(g.a, lines);
        var l: Buf = .{};
        try l.s(g.a, "boink_keep = ");
        try l.copy(g.a, pc.buf, pc.start, pc.end, pc.mapped);
        try out.append(g.a, l);
        return out.toOwnedSlice(g.a);
    }

    fn textHole(g: *Gen, loc: u32, what: []const u8, codes: []const Code, result: Buf) E!u32 {
        g.table = .texts;
        const bs = try g.bindings(codes, null);
        const lines = try g.prelude(bs, "boink_m");
        g.next_deps = try g.readSet(bs);
        g.next_why = boundWhy(bs);
        return g.addArm(&g.texts, true, loc, what, lines, result);
    }

    /// FUNCTION HOLE (DS3): the whole code of a text hole or a plain attribute value is one
    /// function of the script: `{left}`, or `{T.left}` for one of `<script module>`. It has
    /// no template name. Roc would report "missing method to_str" there.
    fn checkFunctionHole(g: *Gen, e: parse.Expr) E!void {
        const t = e.toks;
        var name: []const u8 = "";
        var qual = false;
        if (t.len == 1 and t[0].kind == .lower) {
            name = g.src[t[0].start..t[0].end];
        } else if (t.len == 3 and t[0].kind == .upper and t[1].kind == .dot and t[2].kind == .lower and
            std.mem.eql(u8, g.src[t[0].start..t[0].end], g.arg_names.module[0 .. g.arg_names.module.len - 1]))
        {
            name = g.src[t[2].start..t[2].end];
            qual = true;
        } else return;
        const bare = if (qual) null else g.resolve(name);
        const module = qual or (bare != null and bare.? == .module_item);
        if (!qual and bare != null and !module) return;
        for (g.fns) |*f| if (f.lambda and f.module == module and std.mem.eql(u8, f.name, name)) {
            const q = if (qual) g.arg_names.module else "";
            return g.fail(e.span.start, "FUNCTION HOLE", "`{s}{s}` is a function of the script: call it, `{{{s}{s}(model)}}`.", .{ q, name, q, name });
        };
    }

    fn simpleHole(g: *Gen, loc: u32, what: []const u8, w: []const u8, e: parse.Expr) E!u32 {
        const c = g.exprCode(e);
        g.table = .texts;
        const r = try g.wrapped(w, c);
        return g.textHole(loc, what, &.{c}, r);
    }

    // Handlers.

    const Block = struct { lines: std.ArrayList(Buf) = .empty, result: Buf = .{} };

    fn asExpr(g: *Gen, b: Block) !Buf {
        if (b.lines.items.len == 0) return b.result;
        var o: Buf = .{};
        try o.s(g.a, "{\n");
        for (b.lines.items) |l| try g.indented(&o, l);
        try g.indented(&o, b.result);
        try o.s(g.a, "}");
        return o;
    }

    /// Append `b` with one more tab on each non-empty line, then a newline.
    fn indented(g: *Gen, o: *Buf, b: Buf) !void {
        const t = b.text.items;
        var p: usize = 0;
        while (true) {
            const nl = std.mem.indexOfScalarPos(u8, t, p, '\n') orelse t.len;
            if (nl > p) try o.s(g.a, "\t");
            const base: u32 = @intCast(o.text.items.len);
            for (b.runs.items) |r| if (r.at >= p and r.at < nl) try o.runs.append(g.a, .{ .at = base + (r.at - @as(u32, @intCast(p))), .src = r.src, .len = r.len });
            try o.s(g.a, t[p..nl]);
            try o.s(g.a, "\n");
            if (nl >= t.len) break;
            p = nl + 1;
        }
    }

    fn usesName(g: *Gen, c: Code, name: []const u8) !bool {
        for (try g.uses(c)) |u| if (std.mem.eql(u8, u.name, name)) return true;
        return false;
    }

    /// `{ ..x, a: { ..x.a, b: rhs } }` for path `a.b` under `x`.
    fn pathUpdate(g: *Gen, x: []const u8, path: []const []const u8, rhs: Buf) error{OutOfMemory}!Buf {
        if (path.len == 0) return rhs;
        var o: Buf = .{};
        try o.f(g.a, "{{ ..{s}, {s}: ", .{ x, path[0] });
        const inner = try g.print("{s}.{s}", .{ x, path[0] });
        try o.buf(g.a, try g.pathUpdate(inner, path[1..], rhs));
        try o.s(g.a, " }");
        return o;
    }

    /// `{ ..m, f: rhs }`, or in a component the `over` of the bindable prop `f`.
    fn rootSet(g: *Gen, mv: []const u8, field: []const u8, rhs: Buf) !Buf {
        var o: Buf = .{};
        if (g.component) {
            g.markProps();
            g.markEnv();
            try o.f(g.a, "(boink_props.{s}.over)({s}, boink_env, boink_d, |_| ", .{ field, mv });
            try o.buf(g.a, rhs);
            try o.s(g.a, ")");
        } else {
            try o.f(g.a, "{{ ..{s}, {s}: ", .{ mv, field });
            try o.buf(g.a, rhs);
            try o.s(g.a, " }");
        }
        return o;
    }

    /// `boink_over_f(m, fun)`; in a component the `over` of the bindable prop `f`:
    /// `(props.f.over)(m, env, d, fun)`.
    fn overField(g: *Gen, mv: []const u8, field: []const u8, fun: Buf) !Buf {
        var o: Buf = .{};
        if (g.component) {
            g.markProps();
            g.markEnv();
            try o.f(g.a, "(boink_props.{s}.over)({s}, boink_env, boink_d, ", .{ field, mv });
        } else {
            if (!inList(g.over_fields.items, field)) try g.over_fields.append(g.a, field);
            try o.f(g.a, "boink_over_{s}({s}, ", .{ field, mv });
        }
        try o.buf(g.a, fun);
        try o.s(g.a, ")");
        return o;
    }

    /// The model after writing `rhs` to place `p`. `rhs_uses_root`: `rhs`
    /// reads the old value by the root's own name (`todos = todos.append(x)`).
    fn writePlace(g: *Gen, mv: []const u8, p: Place, rhs: Buf, rhs_uses_root: bool) E!Buf {
        switch (p.root) {
            // `model = ...` is refused in a component (`noteBody`).
            .model => return rhs,
            // A part value is read-only: the analysis reports a write to it (AW6.4, `partWrite`).
            .part, .arg, .iter => unreachable,
            // Through the updater, at the place of the match value; a stale case writes nothing.
            .payload => |k| {
                const pi = &g.pays.items[k];
                pi.used_over = true;
                const x = pi.name;
                const y = if (!rhs_uses_root and usesWord(rhs.text.items, x)) "boink_x" else x;
                const param = if (p.path.len > 0 or rhs_uses_root) y else "_";
                const ep = pi.place.?;
                var upd: Buf = .{};
                try upd.f(g.a, "boink_payover_{d}_{d}_{s}({d}, {s}, |{s}| ", .{ pi.match, pi.case, x, pi.case, try g.oldOf(ep), param });
                try upd.buf(g.a, try g.pathUpdate(y, p.path, rhs));
                try upd.s(g.a, ")");
                return g.writePlace(mv, ep, upd, true);
            },
            .field => |fname| {
                if (p.path.len == 0 and !rhs_uses_root) return g.rootSet(mv, fname, rhs);
                var fun: Buf = .{};
                try fun.f(g.a, "|{s}| ", .{fname});
                try fun.buf(g.a, try g.pathUpdate(fname, p.path, rhs));
                return g.overField(mv, fname, fun);
            },
            .item => |id| {
                const x = g.eaches.items[id].item_name;
                g.eaches.items[id].used_over = true;
                g.markEnv();
                var o: Buf = .{};
                // A write through a snippet name: a local or the parameter of the handler can have the
                // name of the item, which the snippet does not see.
                const y = if (!rhs_uses_root and usesWord(rhs.text.items, x)) "boink_x" else x;
                const param = if (p.path.len > 0 or rhs_uses_root) y else "_";
                try o.f(g.a, "boink_over_{d}({s}{s}, boink_env, boink_d, |{s}| ", .{ id, try g.eachSa(id), mv, param });
                try o.buf(g.a, try g.pathUpdate(y, p.path, rhs));
                try o.s(g.a, ")");
                return o;
            },
        }
    }

    /// `over` of a component scope: the model with `boink_f` applied at place `p`.
    fn overPlace(g: *Gen, mv: []const u8, p: Place) E![]const u8 {
        switch (p.root) {
            .field => |fname| if (p.path.len == 0) return (try g.overField(mv, fname, try Buf.of(g.a, "boink_f"))).text.items,
            .item => |id| if (p.path.len == 0) {
                g.eaches.items[id].used_over = true;
                g.markEnv();
                return g.print("boink_over_{d}({s}{s}, boink_env, boink_d, boink_f)", .{ id, try g.eachSa(id), mv });
            },
            .model => return g.print("boink_f({s})", .{mv}),
            .part, .arg, .iter => unreachable,
            .payload => {},
        }
        return (try g.writePlace(mv, p, try Buf.of(g.a, try g.print("boink_f({s})", .{try g.oldOf(p)})), true)).text.items;
    }

    // ---- handler bodies: the lowering (docs/BOINK_HANDLER_BODIES.md 3.3) ----

    /// The lines boink writes before a leaf or a statement: reads of the model into fresh
    /// locals (`boink_r1 = $boink_m.draft`), so that no closure given to `boink_over_*`
    /// captures the model (5.8 rule 1). `names`: the template name and its local.
    const mvar = "$boink_m";

    const Hoist = struct { lines: std.ArrayList(Buf) = .empty, names: std.ArrayList([2][]const u8) = .empty };

    /// A read of the template name of kind `k` in place, on the current model.
    fn inplaceRead(g: *Gen, name: []const u8, k: BindKind) E![]const u8 {
        const mv = mvar;
        switch (k) {
            .field => |fname| return g.fieldGet(mv, fname),
            .model => return mv,
            .item => |id| return g.itemCall(id, mv),
            .index => |id| return g.print("({s})", .{try g.eachIdx(id)}),
            .selected => |id| {
                g.eaches.items[id].used_sel = true;
                g.markEnv();
                return g.print("boink_sel_{d}({s}{s}, boink_env, boink_d)", .{ id, try g.eachSa(id), mv });
            },
            .event => {
                // Bound once at the start of the act (`renderBody`).
                for (g.cur_params.items) |n| if (std.mem.eql(u8, n, name)) return name;
                try g.cur_params.append(g.a, name);
                return name;
            },
            .prop => |pname| {
                g.markProps();
                g.markEnv();
                return g.print("(boink_props.{s})({s}, boink_env, boink_d)", .{ pname, mv });
            },
            .alias => |al| {
                const p = try g.placeIn(al.root, al.path, al.scope_len) orelse unreachable;
                return g.readPlace(p, mv);
            },
            .ctx => |each| {
                g.uses_ctx = true;
                if (each) |id| {
                    g.eaches.items[id].used_zoom = true;
                    g.markD();
                    return g.print("Ctx.zoom(boink_ctx, boink_zoom_{d}, boink_d)", .{id});
                }
                return "boink_ctx";
            },
            .part => |p| return g.print("boink_v{d}", .{p}),
            .arg => |ai| return g.argRead(ai, mv),
            .module_item => |mname| return g.print("{s}{s}", .{ g.arg_names.module, mname }),
            .const_, .barrier => unreachable,
        }
    }

    /// The text that stands for a use of `name` (kind `k`): in place, or, with `hoist` or for
    /// a `{@const}`, a fresh local read before (`h`).
    fn readOf(g: *Gen, name: []const u8, k: BindKind, hoist: bool, h: *Hoist) E![]const u8 {
        const reads_model = switch (k) {
            .field, .model, .item, .selected, .prop, .alias, .const_ => true,
            else => false,
        };
        if (!reads_model or !(hoist or k == .const_)) return g.inplaceRead(name, k);
        for (h.names.items) |nl| if (std.mem.eql(u8, nl[0], name)) return nl[1];
        g.r_counter += 1;
        const local = try g.print("boink_r{d}", .{g.r_counter});
        var line: Buf = .{};
        try line.f(g.a, "{s} = ", .{local});
        if (k == .const_) {
            // Its own names bound in a block: no name outside it is a template name.
            var c = k.const_;
            // JF5: a payload in a guarded act reads the value at the act start when a write
            // in the act changed the case.
            if (g.act_guard) if (c.pay) |pid| if (g.inCase(pid)) {
                const pi = &g.pays.items[pid];
                pi.used_or = true;
                pi.used = true;
                const pat = try g.print("boink_pay_or_{d}_{d}_{s}({d}, {{e}}, boink_cs{d})", .{ pi.match, pi.case, pi.name, pi.case, pi.match });
                c.code = try g.spliceCode(pat, &.{.{ .key = "e", .code = g.exprCode(g.matches.items[pi.match].m.e) }});
            };
            const deps = try g.boundIn(&.{c.code}, c.scope_len, null);
            var apart = g.foreign(c, g.scope.items.len);
            for (deps) |b| if (b.kind == .const_) {
                apart = apart or b.own != null or g.foreign(b.kind.const_, g.scope.items.len);
            };
            if (apart and deps.len > 0) {
                // A local of the handler, or its parameter, can have a name of the block. Roc warns
                // about a block after such a name, so the block is a function before them.
                var f: Buf = .{};
                // Its model parameter is not `boink_m`, the act's own, which Roc would not let it shadow.
                const text = try g.constText(c.code, deps, "boink_mm");
                // A constant of an index reads no model.
                try f.f(g.a, "boink_c_{s} = |{s}boink_mm| ", .{ local, if (usesWord(text.text.items, "boink_mm")) "" else "_" });
                try f.buf(g.a, text);
                try g.act_consts.append(g.a, f);
                try line.f(g.a, "boink_c_{s}({s})", .{ local, mvar });
            } else try line.buf(g.a, try g.constText(c.code, deps, mvar));
        } else try line.s(g.a, try g.inplaceRead(name, k));
        try h.lines.append(g.a, line);
        try h.names.append(g.a, .{ name, local });
        return local;
    }

    /// `c` with each use of a template name (in `uses`, not `exclude`) replaced by its read.
    fn subst(g: *Gen, c: Code, luses: []const lex.Use, exclude: ?[]const u8, hoist: bool, h: *Hoist) E!Buf {
        var b: Buf = .{};
        var last = c.start;
        for (luses) |u| {
            if (u.start < c.start or u.start >= c.end) continue;
            if (exclude) |x| if (std.mem.eql(u8, x, u.name)) continue;
            const k = g.resolve(u.name) orelse continue;
            const rep_ = try g.readOf(u.name, k, hoist, h);
            try b.code(g.a, c, last, u.start);
            // A `<script module>` item (DS4): `T.` is not mapped, the name maps to its use.
            const pre = if (k == .module_item) g.arg_names.module else "";
            const rep = rep_[pre.len..];
            // A record pun `{ zz: 1, q }` names the field too: `{ zz: 1, q: <read> }` (PN1).
            if (isPun(c, u.start)) try b.f(g.a, "{s}: ", .{u.name});
            try b.s(g.a, pre);
            // The read maps to the name it stands for.
            if (c.srcAt(u.start)) |at| try b.runs.append(g.a, .{ .at = @intCast(b.text.items.len), .src = at, .len = @intCast(@min(rep.len, u.name.len)) });
            try b.s(g.a, rep);
            last = u.start + @as(u32, @intCast(u.name.len));
        }
        try b.code(g.a, c, last, c.end);
        return b;
    }

    /// The name at `at` is a record pun: a field of a record literal (`{` or `,` before it,
    /// `}` or `,` after it, and `{` the bracket around it), which names a field and its value.
    /// `{ q }` with no comma is a block that gives `q`, not a pun.
    fn isPun(c: Code, at: u32) bool {
        const i = for (c.toks, 0..) |t, k| {
            if (t.start == at) break k;
        } else return false;
        if (i == 0 or i + 1 >= c.toks.len) return false;
        const before = c.toks[i - 1].kind;
        const after = c.toks[i + 1].kind;
        if (!(before == .lbrace or before == .comma) or !(after == .rbrace or after == .comma)) return false;
        if (before == .lbrace and after == .rbrace) return false;
        var depth: usize = 0;
        var k = i;
        while (k > 0) {
            k -= 1;
            switch (c.toks[k].kind) {
                .rparen, .rbrack, .rbrace => depth += 1,
                .lparen, .lbrack, .lbrace => {
                    if (depth == 0) return c.toks[k].kind == .lbrace;
                    depth -= 1;
                },
                else => {},
            }
        }
        return false;
    }

    fn usesIn(luses: []const lex.Use, c: Code, name: []const u8) bool {
        for (luses) |u| if (u.start >= c.start and u.start < c.end and std.mem.eql(u8, u.name, name)) return true;
        return false;
    }

    /// `$boink_m = <b>`.
    fn assign(g: *Gen, b: Buf) !Buf {
        var o: Buf = .{};
        try o.f(g.a, "{s} = ", .{mvar});
        try o.buf(g.a, b);
        return o;
    }

    /// The lines of a leaf: its reads, then the reassignment of the model (3.3).
    fn renderLeaf(g: *Gen, lf: Leaf, luses: []const lex.Use) E![]Buf {
        var h: Hoist = .{};
        const mv = mvar;
        switch (lf.kind) {
            .write => |w| {
                const t = w.target;
                const direct = g.resolve(t.root) orelse return g.fail(t.pos, "WRITE", "`{s}` is not a model field or an item: a handler writes those.", .{t.root});
                const p = try g.place(t.root, t.path) orelse return g.fail(t.pos, "WRITE", "`{s}` is not a model field or an item: a handler writes those.", .{t.root});
                if (try g.editForm(w)) |ef| if (try g.renderEdit(w, ef, p, luses, &h)) |ls| return ls;
                const is_alias = direct == .alias;
                const exclude: ?[]const u8 = if (is_alias) null else t.root;
                const rhs_uses = !is_alias and usesIn(luses, w.rhs, t.root);
                // A closure (`boink_over_*`, a component's scope) is given the right side.
                const closure = g.component or switch (p.root) {
                    .field => p.path.len > 0 or rhs_uses,
                    .item, .part, .payload, .arg, .iter => true,
                    .model => false,
                };
                const rhs = try g.subst(w.rhs, luses, exclude, closure, &h);
                try h.lines.append(g.a, try g.assign(try g.writePlace(mv, p, rhs, rhs_uses)));
            },
            .model => |c| {
                const rhs = try g.subst(c, luses, null, g.component, &h);
                try h.lines.append(g.a, try g.assign(try g.writePlace(mv, .{ .root = .model, .path = &.{} }, rhs, false)));
            },
            .drop => |t| {
                const p = try g.place(t.root, &.{});
                if (p == null or p.?.root != .item or p.?.path.len != 0)
                    return g.fail(t.pos, "DROP", "`drop({s})`: `{s}` is not an `{{#each}}` item.", .{ t.root, t.root });
                const id = p.?.root.item;
                g.eaches.items[id].used_drop = true;
                g.markEnv();
                try h.lines.append(g.a, try Buf.of(g.a, try g.print("{s} = boink_drop_{d}({s}{s}, boink_env, boink_d)", .{ mv, id, try g.eachSa(id), mv })));
            },
            .select => {
                const id = g.each_stack.items[g.each_stack.items.len - 1];
                g.eaches.items[id].used_select = true;
                g.markEnv();
                try h.lines.append(g.a, try Buf.of(g.a, try g.print("{s} = boink_select_{d}({s}{s}, boink_env, boink_d)", .{ mv, id, try g.eachSa(id), mv })));
            },
        }
        return h.lines.items;
    }

    /// The item of an `{#each}` and the field a leaf writes (`todo.draft = ...`), or null.
    fn itemField(g: *Gen, lf: Leaf) ?struct { id: u32, field: []const u8 } {
        if (lf.kind != .write) return null;
        const t = lf.kind.write.target;
        if (t.path.len != 1) return null;
        const k = g.resolve(t.root) orelse return null;
        if (k != .item) return null;
        return .{ .id = k.item, .field = t.path[0] };
    }

    /// The number of leaves from `li` that boink writes as one item update (V2, option 2f of
    /// docs/BOINK_RUN_WRITES.md 12.7): writes to distinct fields of one `{#each}` item, each
    /// right after the one before (no text between them but white space), in one run. A
    /// later one may read the item only at fields no write before it in the group wrote,
    /// and no other template name, so the old item it reads is the one the writes in order
    /// would give it. 1: no fusion. The write set stays the fields (`writeSet` of the leaves).
    fn fuseLen(g: *Gen, body: *const Body, li: usize) E!usize {
        const first = g.itemField(body.leaves[li]) orelse return 1;
        const name = body.leaves[li].kind.write.target.root;
        var n: usize = 1;
        while (li + n < body.leaves.len) : (n += 1) {
            const prev = body.leaves[li + n - 1];
            const lf = body.leaves[li + n];
            const f = g.itemField(lf) orelse break;
            if (f.id != first.id or lf.run != prev.run or lf.first != prev.end) break;
            if (!std.mem.eql(u8, lf.kind.write.target.root, name)) break;
            const gap = body.buf[body.toks[prev.end - 1].end..body.toks[lf.first].start];
            if (std.mem.indexOfScalar(u8, gap, '#') != null) break;
            // Distinct fields; the reads of this one see none of the fields written before it.
            var ok = true;
            const rhs = lf.kind.write.rhs;
            for (body.leaves[li .. li + n]) |w| {
                const wf = w.kind.write.target.path[0];
                if (std.mem.eql(u8, wf, f.field)) ok = false;
                for (body.uses) |u| if (u.start >= rhs.start and u.start < rhs.end and std.mem.eql(u8, u.name, name)) {
                    if (u.path.len == 0 or std.mem.eql(u8, u.path[0], wf)) ok = false;
                };
            }
            for (body.uses) |u| if (u.start >= rhs.start and u.start < rhs.end and !std.mem.eql(u8, u.name, name)) {
                if (g.resolve(u.name)) |k| if (k != .event) {
                    ok = false;
                };
            };
            if (!ok) break;
        }
        return n;
    }

    /// The lines of `n` fused leaves from `li` (`fuseLen`): the reads of the first, then
    /// `$boink_m = boink_over_K($boink_m, env, d, |todo| { ..todo, a: x, b: y })`.
    fn renderFused(g: *Gen, body: *const Body, li: usize, n: usize) E![]Buf {
        var h: Hoist = .{};
        const tk = body.toks;
        const id = g.itemField(body.leaves[li]).?.id;
        const x = g.eaches.items[id].item_name;
        g.eaches.items[id].used_over = true;
        g.markEnv();
        var o: Buf = .{};
        try o.f(g.a, "boink_over_{d}({s}{s}, boink_env, boink_d, |{s}| {{ ..{s}", .{ id, try g.eachSa(id), mvar, x, x });
        for (body.leaves[li .. li + n]) |lf| {
            const w = lf.kind.write;
            var luses: std.ArrayList(lex.Use) = .empty;
            for (body.uses) |u| if (u.start >= tk[lf.first].start and u.start < tk[lf.end - 1].end) try luses.append(g.a, u);
            try o.f(g.a, ", {s}: ", .{w.target.path[0]});
            try o.buf(g.a, try g.subst(w.rhs, luses.items, w.target.root, true, &h));
        }
        try o.s(g.a, " })");
        try h.lines.append(g.a, try g.assign(o));
        return h.lines.items;
    }

    /// The V report line of arm `arm` (BOINK_RUN_WRITES 3.2, 15.1): its bit, `arm + 1`, into
    /// the act's mask (`$boink_a`), which the act reports once, at its end.
    fn armReport(g: *Gen, arm: u32) !Buf {
        return Buf.of(g.a, try g.print("{s} = {s}.bitwise_or({d})", .{ avar, avar, @as(u64, 1) << @intCast(arm + 1) }));
    }

    /// The act's arm mask: bit 0 (the base report: the act ran), then a bit for each arm
    /// that ran. A `var`, so an arm in a loop sets its bit once for the act, and the act
    /// makes one host call however many arms ran.
    const avar = "$boink_a";

    /// The comments in `gap` (text between two tokens): the one on the first line (after
    /// the token before), and those on lines of their own.
    fn gapComments(gap: []const u8, full: *std.ArrayList([]const u8), a: Allocator) !?[]const u8 {
        var first: ?[]const u8 = null;
        var it = std.mem.splitScalar(u8, gap, '\n');
        var k: usize = 0;
        while (it.next()) |seg| : (k += 1) {
            const h = std.mem.indexOfScalar(u8, seg, '#') orelse continue;
            const c = std.mem.trimEnd(u8, seg[h..], " \t\r");
            if (k == 0) first = c else try full.append(a, c);
        }
        return first;
    }

    /// The splice of a body (3.3): its text copied line by line, each line indented by its
    /// depth, template names read on the current model, each leaf replaced by its lines.
    const Splice = struct {
        g: *Gen,
        body: *const Body,
        o: *Buf,
        line: Buf = .{},
        line_depth: usize = 0,
        span: ?u32 = null,
        prev_end: u32 = 0,

        fn flush(s: *Splice, comment: ?[]const u8) !void {
            const a = s.g.a;
            if (s.span) |sp| try s.line.copy(a, s.body.buf, sp, s.prev_end, s.body.mapped);
            s.span = null;
            if (comment) |c| {
                if (s.line.text.items.len > 0) try s.line.s(a, " ");
                try s.line.s(a, c);
            }
            if (s.line.text.items.len > 0) try s.g.indentedN(s.o, s.line, s.line_depth);
            s.line = .{};
        }
        fn put(s: *Splice, depth: usize, b: Buf) !void {
            try s.g.indentedN(s.o, b, depth);
        }
    };

    fn splice(g: *Gen, body: *const Body, o: *Buf, reports: bool) E!void {
        const tk = body.toks;
        const buf = body.buf;
        const use_at = try g.a.alloc(?u32, tk.len);
        @memset(use_at, null);
        {
            var u: usize = 0;
            for (tk, 0..) |t, j| {
                while (u < body.uses.len and body.uses[u].start < t.start) u += 1;
                if (u < body.uses.len and body.uses[u].start == t.start) use_at[j] = @intCast(u);
            }
        }
        const leaf_at = try g.a.alloc(?u32, tk.len);
        @memset(leaf_at, null);
        for (body.leaves, 0..) |lf, k| leaf_at[lf.first] = @intCast(k);
        // `{@const}` reads outside the leaves, before their statements.
        const pre = try g.a.alloc(Hoist, tk.len);
        @memset(pre, .{});
        {
            var li: usize = 0;
            for (0..tk.len) |j| {
                while (li < body.leaves.len and body.leaves[li].end <= j) li += 1;
                if (li < body.leaves.len and body.leaves[li].first <= j) continue;
                const u = use_at[j] orelse continue;
                const k = g.resolve(body.uses[u].name) orelse continue;
                if (k != .const_) continue;
                _ = try g.readOf(body.uses[u].name, k, true, &pre[body.hoist[j]]);
            }
        }
        var s: Splice = .{ .g = g, .body = body, .o = o, .prev_end = @min(body.start, tk[0].start) };
        var depth: usize = 0;
        var force = true;
        var i: usize = 0;
        while (i < tk.len) {
            const t = tk[i];
            const leaf = leaf_at[i];
            const has_pre = pre[i].lines.items.len > 0;
            var full: std.ArrayList([]const u8) = .empty;
            const trailing = try gapComments(buf[s.prev_end..t.start], &full, g.a);
            var brk = force or t.semi or t.nl_before or leaf != null or has_pre;
            if (brk and !force and leaf == null and !has_pre and t.nl_before and !t.semi and isWord(buf, t, "else") and trailing == null and full.items.len == 0) {
                // `}` then `else` on the next line: one line, as Roc writes it.
                if (s.span) |sp| try s.line.copy(g.a, buf, sp, s.prev_end, body.mapped);
                try s.line.s(g.a, " ");
                s.span = t.start;
                brk = false;
            } else if (brk) {
                try s.flush(trailing);
                for (full.items) |c| try s.put(depth, try Buf.of(g.a, c));
                const d = if (isCloseTok(t.kind) and depth > 0) depth - 1 else depth;
                for (pre[i].lines.items) |l| try s.put(d, l);
                if (leaf) |li| {
                    const lf = body.leaves[li];
                    const run = body.runs[lf.run];
                    if (reports and run.first == li) if (run.arm) |arm| try s.put(d, try g.armReport(arm));
                    // Writes to fields of one item, one after the other: one item update (2f).
                    const n = try g.fuseLen(body, li);
                    const last = body.leaves[li + n - 1];
                    const end_pos = tk[last.end - 1].end;
                    if (n > 1) {
                        for (try g.renderFused(body, li, n)) |l| try s.put(d, l);
                    } else {
                        var luses: std.ArrayList(lex.Use) = .empty;
                        for (body.uses) |u| if (u.start >= t.start and u.start < end_pos) try luses.append(g.a, u);
                        for (try g.renderLeaf(lf, luses.items)) |l| try s.put(d, l);
                    }
                    s.prev_end = end_pos;
                    i = last.end;
                    force = true;
                    continue;
                }
                s.line_depth = d;
                s.span = t.start;
            } else if (s.span == null) s.span = s.prev_end;
            // `ctx.at(...).run!(t)`: `t` goes to its wrapper, `boink_at_N(t)` (X2).
            for (g.cur_at) |site| if (site.arg == i or site.end == i) {
                if (s.span) |sp| try s.line.copy(g.a, buf, sp, t.start, body.mapped);
                if (site.arg == i and g.component) {
                    // RT2: the binds' `Scope`s and the place of the call (`bindWriterOf`).
                    g.markProps();
                    g.markEnv();
                    g.markD();
                    try s.line.s(g.a, try g.print("boink_at_{d}(boink_props, boink_env, boink_d, ", .{site.helper}));
                } else try s.line.s(g.a, if (site.arg == i) try g.print("boink_at_{d}(", .{site.helper}) else ")");
                s.span = t.start;
            };
            if (use_at[i]) |u| if (g.resolve(body.uses[u].name)) |k| {
                if (s.span) |sp| try s.line.copy(g.a, buf, sp, t.start, body.mapped);
                // A `{@const}` (or a payload) outside the leaves was read before its statement,
                // into `pre` (MH1): the same local, not a fresh one that no line binds.
                var h: Hoist = .{};
                const hp = if (k == .const_) &pre[body.hoist[i]] else &h;
                const rep = try g.readOf(body.uses[u].name, k, false, hp);
                if (body.mapped) try s.line.runs.append(g.a, .{ .at = @intCast(s.line.text.items.len), .src = t.start, .len = @intCast(@min(rep.len, t.end - t.start)) });
                try s.line.s(g.a, rep);
                s.span = t.start + @as(u32, @intCast(body.uses[u].name.len));
            };
            // The `.at(...)` of a `ctx.at` call: its writers are in the wrapper.
            const at_site = for (g.cur_at) |site| {
                if (site.ctx == i) break site;
            } else null;
            if (at_site) |site| {
                s.prev_end = tk[site.close].end;
                s.span = s.prev_end;
                force = false;
                i = site.close + 1;
                continue;
            }
            if (isOpenTok(t.kind)) depth += 1;
            if (isCloseTok(t.kind) and depth > 0) depth -= 1;
            s.prev_end = t.end;
            force = false;
            i += 1;
        }
        var full: std.ArrayList([]const u8) = .empty;
        const trailing = try gapComments(buf[s.prev_end..@max(s.prev_end, body.end)], &full, g.a);
        try s.flush(trailing);
        for (full.items) |c| try s.put(0, try Buf.of(g.a, c));
        // The last line's newline: the caller writes lines.
        if (o.text.items.len > 0 and o.text.items[o.text.items.len - 1] == '\n') o.text.items.len -= 1;
    }

    /// The text of the act (3.3): `var $boink_m = m`, the body with each leaf replaced by
    /// its lines, then `$boink_m`. With `reports`, the V reports (15.1): the mask with the
    /// base bit first, then each arm's bit before its first leaf. `with`: the act has the
    /// `Ctx` and reports its mask at its end; a pure act returns it (`Gen.acts_mask`).
    fn renderBody(g: *Gen, body: *const Body, pre: ?*const Body, reports: bool, with: bool) E!Block {
        var blk: Block = .{};
        g.cur_params.clearRetainingCapacity();
        g.act_consts.clearRetainingCapacity();
        try blk.lines.append(g.a, try Buf.of(g.a, try g.print("var {s} = boink_m", .{mvar})));
        // The reports (BOINK_RUN_WRITES 3.2, 15.1): an act with arms reports its mask once, at
        // its end; an act with none (it reports edits) reports the base, `"1"`, first.
        var arms = false;
        for (body.runs) |r| if (r.arm != null) {
            arms = true;
        };
        if (reports) try blk.lines.append(g.a, try Buf.of(g.a, if (arms) try g.print("var {s} = 1.U64", .{avar}) else "Ctx.edit!(boink_ctx, \"arm\", \"1\")"));
        // FM2 (EV G2): the write of a merged `bind:` comes first, in the same act.
        if (pre) |pb| for (pb.leaves) |lf| for (try g.renderLeaf(lf, pb.uses)) |l| try blk.lines.append(g.a, l);
        if (body.toks.len == 0) {
            // `bind:`: one write, made by boink.
            for (body.leaves) |lf| for (try g.renderLeaf(lf, body.uses)) |l| try blk.lines.append(g.a, l);
        } else {
            var o: Buf = .{};
            try g.splice(body, &o, reports);
            try blk.lines.append(g.a, o);
        }
        // The handler's parameter, when the body reads it: `e = ev` (a subscription's value of `ev`).
        for (g.cur_params.items) |name| {
            const k = g.resolve(name).?.event;
            g.uses_ev[@backingInt(g.table)] = true;
            const typed = if (std.mem.eql(u8, name, bind_event)) null else g.cur_typed;
            if (typed) |t| if (t.import.len > 0) try g.addImport(t.import);
            const v = if (typed) |t| try std.mem.replaceOwned(u8, g.a, t.value, "{ev}", "boink_ev") else if (k.len == 0) "boink_ev" else try std.mem.replaceOwned(u8, g.a, k, "{ev}", "boink_ev");
            try blk.lines.insert(g.a, if (reports) 2 else 1, try Buf.of(g.a, try g.print("{s} = {s}", .{ name, v })));
        }
        try blk.lines.insertSlice(g.a, 0, g.act_consts.items);
        if (reports and arms and with) try blk.lines.append(g.a, try Buf.of(g.a, try g.print("Ctx.edit!(boink_ctx, \"arm\", {s}.to_str())", .{avar})));
        try blk.result.s(g.a, mvar);
        return blk;
    }

    /// The act `blk` under the case guard of each case around it (JF5): `boink_csM` is the
    /// match value at the start of the act; when a case is not its own, the act returns
    /// the model as it is.
    /// `pair`: a pure act with arms, whose result is the model and its mask.
    fn guardAct(g: *Gen, blk0: Block, pair: bool) E!Block {
        var blk = blk0;
        if (pair) {
            var r: Buf = .{};
            try r.s(g.a, "(");
            try r.buf(g.a, blk.result);
            try r.s(g.a, ", " ++ avar ++ ")");
            blk.result = r;
        }
        var out: Block = .{};
        var cond: std.ArrayList(u8) = .empty;
        for (g.case_stack.items, 0..) |cr, k| {
            const ec = g.exprCode(g.matches.items[cr.match].m.e);
            const deps = try g.boundIn(&.{ec}, cr.scope_len, null);
            var line: Buf = .{};
            try line.f(g.a, "boink_cs{d} = ", .{cr.match});
            try line.buf(g.a, try g.constText(ec, deps, "boink_m"));
            try out.lines.append(g.a, line);
            try cond.print(g.a, "{s}boink_has_{d}_{d}({d}, boink_cs{d})", .{ if (k > 0) " and " else "", cr.match, cr.case, cr.case, cr.match });
            for (g.has_used.items) |h| {
                if (h[0] == cr.match and h[1] == cr.case) break;
            } else try g.has_used.append(g.a, .{ cr.match, cr.case });
        }
        try out.result.f(g.a, "if {s} ", .{cond.items});
        try out.result.buf(g.a, try g.asExpr(blk));
        try out.result.s(g.a, if (pair) " else (boink_m, 0)" else " else boink_m");
        return out;
    }

    /// The payload `pid` is of a case around the act being lowered.
    fn inCase(g: *const Gen, pid: u32) bool {
        const pi = g.pays.items[pid];
        for (g.case_stack.items) |cr| if (cr.match == pi.match and cr.case == pi.case) return true;
        return false;
    }

    /// KE1: the checks of a handler whose parameter `name` is a typed event `t`, on the tokens
    /// of its body. The parameter compared with a string literal (`e == "Enter"`, `match e`
    /// with string arms) is the error KEY EVENT, with the field to compare. A literal of more
    /// than one character compared with a `check` field (`e.key == "Entr"`, an arm of
    /// `match e.key`) must be a key value of the schema: else the error KEY VALUE, with the
    /// nearest key value. A literal compared with `e.code` must be a code value (KE4): else
    /// the error KEY CODE, with the nearest code value.
    fn checkTyped(g: *Gen, t: *const schemam.EventValue, name: []const u8, toks: []const lex.Tok) E!void {
        const src = g.src;
        const isLit = struct {
            fn f(b: []const u8, x: lex.Tok) bool {
                const w = b[x.start..x.end];
                return x.kind == .str and w.len >= 2 and w[0] == '"' and w[w.len - 1] == '"';
            }
        }.f;
        const isCmp = struct {
            fn f(b: []const u8, x: lex.Tok) bool {
                const w = b[x.start..x.end];
                return x.kind == .op and (std.mem.eql(u8, w, "==") or std.mem.eql(u8, w, "!="));
            }
        }.f;
        var checked: ?[]const u8 = null;
        for (t.fields) |f| if (f.check == .key_value) {
            checked = f.name;
        };
        var k: usize = 0;
        while (k < toks.len) : (k += 1) {
            const x = toks[k];
            if (!isWord(src, x, name) or (k > 0 and toks[k - 1].kind == .dot)) continue;
            // The parameter alone, or `name.field` of the checked field: its end and its kind.
            var end = k + 1;
            var field = false;
            var check: schemam.FieldCheck = .none;
            if (end + 1 < toks.len and toks[end].kind == .dot and toks[end + 1].kind == .lower) {
                const fname = src[toks[end + 1].start..toks[end + 1].end];
                const fd = t.field(fname) orelse continue;
                if (fd.check == .none) continue;
                if (end + 2 < toks.len and toks[end + 2].kind == .dot) continue;
                end += 2;
                field = true;
                check = fd.check;
            }
            // The literals it is compared with: `x == "L"`, `"L" == x`, or the arms of `match x { ... }`.
            var lits: std.ArrayList(lex.Tok) = .empty;
            if (end + 1 < toks.len and isCmp(src, toks[end]) and isLit(src, toks[end + 1])) try lits.append(g.a, toks[end + 1]);
            if (k >= 2 and isCmp(src, toks[k - 1]) and isLit(src, toks[k - 2])) try lits.append(g.a, toks[k - 2]);
            if (k > 0 and isWord(src, toks[k - 1], "match") and end < toks.len and toks[end].kind == .lbrace) {
                var depth: usize = 0;
                var j = end;
                while (j < toks.len) : (j += 1) {
                    const y = toks[j];
                    if (y.kind == .lbrace or y.kind == .lparen or y.kind == .lbrack) depth += 1;
                    if (y.kind == .rbrace or y.kind == .rparen or y.kind == .rbrack) {
                        depth -= 1;
                        if (depth == 0) break;
                    }
                    if (depth != 1 or !isLit(src, y) or j + 1 >= toks.len) continue;
                    const nx = toks[j + 1];
                    if (nx.kind == .fat_arrow or nx.kind == .pipe or isWord(src, nx, "if")) try lits.append(g.a, y);
                }
            }
            for (lits.items) |l| {
                const lit = src[l.start..l.end];
                if (!field) {
                    // A typed event with no checked field (a pointer event): `roc check` types it.
                    const f = checked orelse continue;
                    return g.fail(x.start, "KEY EVENT", "`{s}` is an `{s}`, not a `Str`: compare its {s}: `{s}.{s} == {s}`.", .{ name, t.value_type, f, name, f, lit });
                }
                const text = lit[1 .. lit.len - 1];
                if (std.mem.indexOfScalar(u8, text, '\\') != null) continue;
                if (check == .key_code) {
                    if (g.opts.schema.isKeyCode(text)) continue;
                    const best = nearest(g.opts.schema.key_codes, text);
                    return g.fail(l.start, "KEY CODE", "`{s}` is not a code value; did you mean `\"{s}\"`? The `code` of a key event is a code value of the W3C key codes (UI Events KeyboardEvent code Values).", .{ lit, best });
                }
                // One Unicode scalar: a character, not checked.
                var scalars: usize = 0;
                for (text) |c| scalars += @intFromBool(c & 0xC0 != 0x80);
                if (scalars <= 1 or g.opts.schema.isKeyValue(text)) continue;
                const best = nearest(g.opts.schema.key_values, text);
                return g.fail(l.start, "KEY VALUE", "`{s}` is not a key value; did you mean `\"{s}\"`? A key value of more than one character is a named key of the W3C key values (UI Events KeyboardEvent key Values).", .{ lit, best });
            }
        }
    }

    /// EV1: the handler body `toks` reads a field of `wr` of its parameter `name`
    /// (`e.samples`), or uses `name` whole (`draw(e)`, `{ ..e }`): a function it passes the
    /// event to may read those fields. Reads of other fields (`e.x`) do not count.
    fn readsWhen(g: *Gen, wr: schemam.WhenRead, name: []const u8, toks: []const lex.Tok) bool {
        const src = g.src;
        for (toks, 0..) |x, k| {
            if (!isWord(src, x, name) or (k > 0 and toks[k - 1].kind == .dot)) continue;
            if (k + 2 < toks.len and toks[k + 1].kind == .dot and toks[k + 2].kind == .lower) {
                if (inList(wr.fields, src[toks[k + 2].start..toks[k + 2].end])) return true;
                continue;
            }
            return true;
        }
        return false;
    }

    /// The name of `names` with the least edit distance to `text`.
    fn nearest(names: []const []const u8, text: []const u8) []const u8 {
        var best: []const u8 = "";
        var best_d: usize = std.math.maxInt(usize);
        for (names) |n| {
            const d = editDistance(n, text);
            if (d < best_d) {
                best = n;
                best_d = d;
            }
        }
        return best;
    }

    /// A handler that gets a `Ctx`: one that names it (`|e, ctx|`, 4.5.1), or a `name!` call
    /// anywhere in it (also in one `match` branch or a loop, 3.1). The parameter decides, not
    /// a use in the body.
    fn needsCtx(g: *Gen, at: *const parse.Attr, body: *const Body) bool {
        return body.effect or g.hasCtxParam(at);
    }

    // ---- the writers of a task: `ctx.at(...)` (docs/BOINK_TASK_WRITES.md 3.2, step X2) ----

    /// A writer of `ctx.at(...)`: its name in the task's record, its places (one; for a
    /// group, several), the field of each place in a group's record (its last name), its
    /// text in the call, and `named`: `name: path` or a group.
    const AtWriter = struct { name: []const u8, places: []const Place, segs: []const []const []const u8, fields: []const []const u8, group: bool, named: bool, pos: u32, text: []const u8 };

    /// The methods of `Ctx` that start no task and get no reply. A handler with writers may
    /// call them; its other tasks and replies would get the empty own set (X2b), so a
    /// handler with `ctx.at` starts every task with `ctx.at`.
    const ctx_quiet = [_][]const u8{ "log!", "cancel!", "port_send!", "show_modal!", "close_modal!", "focus!", "focus_last!" };

    /// The `ctx.at(...).run!(t)`, `.latest!(k, t)` and `.first!(k, t)` calls of `body`, each with
    /// its wrapper `boink_at_N` (written here), and the writer tokens of all of them in
    /// call order: one writer list for the handler, so each wrapper numbers its writers
    /// from where the one before it stops.
    fn atSites(g: *Gen, body: *const Body) E!struct { sites: []const AtSite, tokens: []const u8 } {
        const tk = body.toks;
        const buf = body.buf;
        var sites: std.ArrayList(AtSite) = .empty;
        var tokens: std.ArrayList(u8) = .empty;
        var base: u32 = 0;
        var other: ?u32 = null;
        var other_name: []const u8 = "";
        var u: usize = 0;
        for (tk, 0..) |t, i| {
            while (u < body.uses.len and body.uses[u].start < t.start) u += 1;
            if (u >= body.uses.len or body.uses[u].start != t.start) continue;
            const k = g.resolve(body.uses[u].name) orelse continue;
            if (k != .ctx) continue;
            const pos = if (body.mapped) t.start else body.start;
            const method: []const u8 = if (i + 2 < tk.len and tk[i + 1].kind == .dot and tk[i + 2].kind == .lower) buf[tk[i + 2].start..tk[i + 2].end] else "";
            if (!std.mem.eql(u8, method, "at")) {
                if (other == null and !inList(&ctx_quiet, method)) {
                    other = pos;
                    other_name = if (method.len > 0) try g.print("{s}.{s}", .{ body.uses[u].name, method }) else body.uses[u].name;
                }
                continue;
            }
            for (body.leaves) |lf| if (i >= lf.first and i < lf.end)
                return g.fail(pos, "PLACE", "`ctx.at(...)` starts a task: it is a statement of its own, not a part of a write.", .{});
            if (i + 3 >= tk.len or tk[i + 3].kind != .lparen) return g.fail(pos, "PLACE", "`ctx.at` takes the paths the task writes: `ctx.at(hits, busy).run!(|io, w| ...)`.", .{});
            const close = lex.matching(tk, i + 3) orelse return g.fail(pos, "PLACE", "`ctx.at(` has no `)`.", .{});
            const meth: []const u8 = if (close + 3 < tk.len and tk[close + 1].kind == .dot and tk[close + 2].kind == .lower and tk[close + 3].kind == .lparen) buf[tk[close + 2].start..tk[close + 2].end] else "";
            // The start modes with a key (`latest!`, F4's `first!`) take it before the task.
            const keyed = std.mem.eql(u8, meth, "latest!") or std.mem.eql(u8, meth, "first!");
            if (!keyed and !std.mem.eql(u8, meth, "run!"))
                return g.fail(pos, "PLACE", "`ctx.at(...)` starts a task: `ctx.at(...).run!(|io, w| ...)`, or with a key `ctx.at(...).latest!(key, |io, w| ...)` or `ctx.at(...).first!(key, |io, w| ...)`.", .{});
            const end = lex.matching(tk, close + 3) orelse return g.fail(pos, "PLACE", "`.{s}(` has no `)`.", .{meth});
            var arg = close + 4;
            if (keyed) arg = (lex.findTop(tk[0..end], close + 4, .comma) orelse end) + 1;
            if (arg >= end) return g.fail(pos, "PLACE", "`ctx.at(...).{s}` needs the task: {s}`|io, w| ...`.", .{ meth, if (keyed) "a key, then " else "" });
            const ws = try g.atWriters(body, i + 4, close, pos);
            const what = try g.shortText(buf[t.start..tk[close].end]);
            const helper = try g.atHelper(ws, base, pos, what);
            for (ws) |w| {
                var m: u64 = 0;
                for (w.places) |p| m |= if (try g.itemLabel(p)) |l| try g.pathBit(l) else try g.writeBits(p);
                if (tokens.items.len > 0) try tokens.append(g.a, ' ');
                try tokens.append(g.a, '>');
                const ls = try g.labelsOf(m);
                // In a route file (RT2) the labels are relative: the engine joins them to the
                // write base of the use, as the handler's own labels (`underScope`).
                const root: []const u8 = if (g.component) "" else "/";
                if (ls.len == 0) try tokens.append(g.a, '/') else {
                    var it = std.mem.splitScalar(u8, ls, ' ');
                    var first = true;
                    while (it.next()) |l| {
                        try tokens.print(g.a, "{s}{s}{s}", .{ if (first) "" else "+", root, l });
                        first = false;
                    }
                }
                try g.ex_leaves.append(g.a, .{ .pos = w.pos, .len = @intCast(w.text.len), .kind = "writer", .what = w.text, .deps = m });
            }
            base += @intCast(ws.len);
            try sites.append(g.a, .{ .ctx = i, .close = close, .arg = arg, .end = end, .helper = helper });
        }
        if (sites.items.len > 0) if (other) |p|
            return g.fail(p, "PLACE", "`{s}` in a handler that starts a task with `ctx.at`: the handler's other tasks and replies would write nothing (its writer list gives them the empty own set). Start this task with `ctx.at(...)` too; `ctx.at(model)` writes all.", .{other_name});
        return .{ .sites = sites.items, .tokens = tokens.items };
    }

    /// The writers of the `ctx.at(` call whose arguments are `toks[from..to]`: paths,
    /// `name: path`, groups `name: (a, b)` (one write, one refresh), and `model`.
    fn atWriters(g: *Gen, body: *const Body, from: usize, to: usize, pos: u32) E![]AtWriter {
        const tk = body.toks;
        const buf = body.buf;
        var out: std.ArrayList(AtWriter) = .empty;
        var j = from;
        while (j < to) {
            const comma = lex.findTop(tk[0..to], j, .comma) orelse to;
            const item = tk[j..comma];
            j = comma + 1;
            if (item.len == 0) {
                if (comma == to) break;
                return g.fail(pos, "PLACE", "`ctx.at(...)` has an empty argument.", .{});
            }
            const ipos = if (body.mapped) item[0].start else pos;
            const text = try g.shortText(buf[item[0].start..item[item.len - 1].end]);
            var name: ?[]const u8 = null;
            var rest = item;
            if (item.len >= 2 and item[0].kind == .lower and !item[0].effect and item[1].kind == .colon) {
                name = buf[item[0].start..item[0].end];
                rest = item[2..];
            }
            if (rest.len == 0) return g.fail(ipos, "PLACE", "`{s}` names no path: `name: path`, or a group `name: (a, b)`.", .{text});
            if (rest[0].kind == .lparen and lex.matching(rest, 0) == rest.len - 1) {
                const gname = name orelse return g.fail(ipos, "PLACE", "A group needs a name: `start: {s}`.", .{text});
                var places: std.ArrayList(Place) = .empty;
                var segs: std.ArrayList([]const []const u8) = .empty;
                var fields: std.ArrayList([]const u8) = .empty;
                var q: usize = 1;
                while (q < rest.len - 1) {
                    const c2 = lex.findTop(rest[0 .. rest.len - 1], q, .comma) orelse rest.len - 1;
                    if (c2 == q) return g.fail(ipos, "PLACE", "The group `{s}` has an empty path.", .{gname});
                    const ap = try g.atPlace(body, rest[q..c2], if (body.mapped) rest[q].start else pos);
                    for (segs.items, fields.items) |sg, f| {
                        if (isPrefix(sg, ap.segs) or isPrefix(ap.segs, sg))
                            return g.fail(ipos, "PLACE", "The group `{s}` has overlapping paths: `{s}` and `{s}`. One write of a group writes each path one time.", .{ gname, try g.segText(sg), try g.segText(ap.segs) });
                        if (std.mem.eql(u8, f, ap.last))
                            return g.fail(ipos, "PLACE", "Two paths of the group `{s}` end in `{s}`: its record has one field for each path.", .{ gname, f });
                    }
                    try places.append(g.a, ap.place);
                    try segs.append(g.a, ap.segs);
                    try fields.append(g.a, ap.last);
                    q = c2 + 1;
                }
                if (places.items.len == 0) return g.fail(ipos, "PLACE", "The group `{s}` names no path.", .{gname});
                try out.append(g.a, .{ .name = gname, .places = places.items, .segs = segs.items, .fields = fields.items, .group = true, .named = true, .pos = ipos, .text = text });
            } else {
                const ap = try g.atPlace(body, rest, if (body.mapped) rest[0].start else ipos);
                const places = try g.a.alloc(Place, 1);
                places[0] = ap.place;
                const segs = try g.a.alloc([]const []const u8, 1);
                segs[0] = ap.segs;
                try out.append(g.a, .{ .name = name orelse ap.last, .places = places, .segs = segs, .fields = &.{}, .group = false, .named = name != null, .pos = ipos, .text = text });
            }
        }
        if (out.items.len == 0) return g.fail(pos, "PLACE", "`ctx.at()` names no path: `ctx.at(hits)`, `ctx.at(hits, busy)`.", .{});
        for (out.items, 0..) |w, k| {
            if (std.mem.eql(u8, w.name, "io")) return g.fail(w.pos, "PLACE", "A writer named `io`: the task's first argument is `io`. Name it: `name: {s}`.", .{w.text});
            for (out.items[0..k]) |v| if (std.mem.eql(u8, v.name, w.name))
                return g.fail(w.pos, "PLACE", "Two writers are named `{s}`: name one, `name: {s}`.", .{ w.name, w.text });
        }
        return out.items;
    }

    /// `x` is a prefix of `y` (the empty path is a prefix of every path).
    fn isPrefix(x: []const []const u8, y: []const []const u8) bool {
        if (x.len > y.len) return false;
        for (x, y[0..x.len]) |p, q| if (!std.mem.eql(u8, p, q)) return false;
        return true;
    }

    fn segText(g: *Gen, segs: []const []const u8) ![]const u8 {
        if (segs.len == 0) return "the whole place";
        return std.mem.join(g.a, ".", segs);
    }

    /// The place of a path in `ctx.at(...)`, its names under the place of `ctx` (the
    /// model, or in an `{#each}` the innermost item), and its last name.
    fn atPlace(g: *Gen, body: *const Body, toks: []const lex.Tok, pos: u32) E!struct { place: Place, segs: []const []const u8, last: []const u8 } {
        const text = body.buf[toks[0].start..toks[toks.len - 1].end];
        const p = try g.asPath(body.buf, toks) orelse
            return g.fail(pos, "PLACE", "`{s}` is not a path: `ctx.at` takes paths of the model (`hits`, `feed.items`), `name: path`, groups `name: (a, b)` and `model`.", .{try g.shortText(text)});
        const pl = try g.place(p.root, p.path) orelse if (g.opts.route) |r|
            return g.fail(pos, "PLACE", "`{s}` is not a field of this {s}'s `Model` or the name of a layout above it: in a {s}, `ctx` is the root's, so `ctx.at` names {s}.", .{ try g.shortText(text), r.word(), r.word(), try g.atNames() })
        else
            return g.fail(pos, "PLACE", "`{s}` is not a model field or an item: `ctx.at` names the places the task writes.", .{p.root});
        const segs: []const []const u8 = switch (pl.root) {
            .field => |f| blk: {
                const head = try g.a.alloc([]const u8, 1);
                head[0] = f;
                break :blk try g.concatPath(head, pl.path);
            },
            .model => &.{},
            .item, .part, .arg, .iter => pl.path,
            .payload => return g.fail(pos, "PLACE", "`{s}` is a payload name of a `{{#match}}` case: `ctx.at` names paths of the model. Name the path of the match value.", .{try g.shortText(text)}),
        };
        // RT2: the `Ctx` of a page or layout is the root's, also in an item: `ctx.at` names
        // its state's fields and the layouts' names, whose places the router binds.
        if (g.opts.route) |r| {
            if (pl.root != .field) return g.fail(pos, "PLACE", "`{s}` is not a field of this {s}'s `Model` or the name of a layout above it: in a {s}, `ctx` is the root's, so `ctx.at` names {s}.", .{ try g.shortText(text), r.word(), r.word(), try g.atNames() });
            return .{ .place = pl, .segs = segs, .last = segs[segs.len - 1] };
        }
        if (g.innermostEach()) |id| {
            const item = g.eaches.items[id].item_name;
            if (pl.root != .item or pl.root.item != id)
                return g.fail(pos, "PLACE", "`{s}` is not a path of the item `{s}`: in an `{{#each}}`, `ctx` is the item's, so `ctx.at` names paths of `{s}` (`{s}`, `{s}.field`).", .{ text, item, item, item, item });
        }
        const last = if (segs.len > 0) segs[segs.len - 1] else switch (pl.root) {
            .item => |id| g.eaches.items[id].item_name,
            else => "model",
        };
        return .{ .place = pl, .segs = segs, .last = last };
    }

    /// `boink_at_N`: the task `t` of a `ctx.at` call as an `Io` task of the place of `ctx`.
    /// It gives `t` the effects of its `Io` and its writers, writer `k` the index `base + k`
    /// in the handler's writer list. One writer with no name: the writer itself (R4).
    fn atHelper(g: *Gen, ws: []const AtWriter, base: u32, pos: u32, what: []const u8) E!u32 {
        try g.addImport("import core.Io");
        try g.addImport("import core.Lens");
        try g.addImport("import core.Writer");
        const n: u32 = @intCast(g.at_helpers.items.len);
        var o: Buf = .{};
        // In a route file (RT2) a writer reaches its place through the `Scope` of the bind,
        // with the env and depth of the handler's call.
        if (g.component) {
            try o.f(g.a, "boink_at_{d} = |boink_props, boink_env, boink_d, boink_t!| |boink_io|\n", .{n});
        } else try o.f(g.a, "boink_at_{d} = |boink_t!| |boink_io|\n", .{n});
        if (ws.len == 1 and !ws[0].named) {
            try o.s(g.a, "\tboink_t!(Io.effects(boink_io), ");
            try g.writerOf(&o, ws[0], base, 1);
            try o.s(g.a, ")");
        } else {
            try o.s(g.a, "\tboink_t!(\n\t\tIo.effects(boink_io),\n\t\t{\n");
            for (ws, 0..) |w, k| {
                try o.f(g.a, "\t\t\t{s}: ", .{w.name});
                try g.writerOf(&o, w, base + @as(u32, @intCast(k)), 3);
                try o.s(g.a, ",\n");
            }
            try o.s(g.a, "\t\t},\n\t)");
        }
        try g.at_helpers.append(g.a, .{ .comment = try g.print("# {s} {s}", .{ try g.locStr(pos), what }), .text = o });
        return n;
    }

    /// `boink_s.a.b`.
    fn segRead(g: *Gen, segs: []const []const u8) ![]const u8 {
        return g.joinPath("boink_s", segs);
    }

    /// `Writer.of(boink_io, k, lens)` of `w`, the lines after the first at `depth` tabs. The
    /// lenses write in place (`{ ..s, f: f(s.f) }`, docs/BOINK_TASK_WRITES.md Y0.6 row 3).
    fn writerOf(g: *Gen, o: *Buf, w: AtWriter, k: u32, depth: usize) E!void {
        if (g.component) return g.bindWriterOf(o, w, k, depth);
        const tabs = "\t\t\t\t\t\t\t\t";
        if (!w.group) {
            const segs = w.segs[0];
            try o.f(g.a, "Writer.of(boink_io, {d}, Lens.new(|boink_s| {s}, ", .{ k, try g.segRead(segs) });
            if (segs.len == 0) {
                try o.s(g.a, "|boink_s, boink_f| boink_f(boink_s)");
            } else if (segs.len == 1 and w.places[0].root == .field) {
                if (!inList(g.over_fields.items, segs[0])) try g.over_fields.append(g.a, segs[0]);
                try o.f(g.a, "boink_over_{s}", .{segs[0]});
            } else {
                try o.s(g.a, "|boink_s, boink_f| ");
                try o.buf(g.a, try g.pathUpdate("boink_s", segs, try Buf.of(g.a, try g.print("boink_f({s})", .{try g.segRead(segs)}))));
            }
            try o.s(g.a, "))");
            return;
        }
        // A group: the record of its paths, and one write of all of them.
        var rec: std.ArrayList(u8) = .empty;
        try rec.appendSlice(g.a, "{ ");
        for (w.segs, w.fields, 0..) |sg, f, x| try rec.print(g.a, "{s}{s}: {s}", .{ if (x > 0) ", " else "", f, try g.segRead(sg) });
        try rec.appendSlice(g.a, " }");
        const t = tabs[0..depth];
        try o.f(g.a, "Writer.of(\n{s}\tboink_io,\n{s}\t{d},\n{s}\tLens.new(\n", .{ t, t, k, t });
        try o.f(g.a, "{s}\t\t|boink_s| {s},\n", .{ t, rec.items });
        try o.f(g.a, "{s}\t\t|boink_s, boink_f| {{\n{s}\t\t\tboink_g = boink_f({s})\n", .{ t, t, rec.items });
        // Paths under a field one at a time, then the fields of the root in one update.
        var cur: []const u8 = "boink_s";
        var top: std.ArrayList(u8) = .empty;
        for (w.segs, w.fields, 0..) |sg, f, x| {
            if (sg.len == 0) {
                cur = try g.print("boink_g.{s}", .{f});
            } else if (sg.len == 1) {
                try top.print(g.a, ", {s}: boink_g.{s}", .{ sg[0], f });
            } else {
                const nv = try g.print("boink_s{d}", .{x + 1});
                const up = try g.pathUpdate(cur, sg, try Buf.of(g.a, try g.print("boink_g.{s}", .{f})));
                try o.f(g.a, "{s}\t\t\t{s} = {s}\n", .{ t, nv, up.text.items });
                cur = nv;
            }
        }
        if (top.items.len > 0) {
            try o.f(g.a, "{s}\t\t\t{{ ..{s}{s} }}\n", .{ t, cur, top.items });
        } else try o.f(g.a, "{s}\t\t\t{s}\n", .{ t, cur });
        try o.f(g.a, "{s}\t\t}},\n{s}\t),\n{s})", .{ t, t, t });
    }

    /// The names `ctx.at` takes in a route file (RT2): its `Model` fields and the names of
    /// the layouts above it.
    fn atNames(g: *Gen) ![]const u8 {
        var names: std.ArrayList([]const u8) = .empty;
        for (g.fields) |f| try names.append(g.a, try g.print("`{s}`", .{f.name}));
        if (names.items.len == 0) return "nothing: this file has no state and no layout above it";
        return joinAnd(g.a, names.items);
    }

    /// A read of the path `segs` (a bind's name, then fields) of a route file through the
    /// bind's `Scope`: `(boink_props.root.get)(boink_s, boink_env, boink_d).user`.
    fn bindRead(g: *Gen, segs: []const []const u8) ![]const u8 {
        return g.joinPath(try g.print("(boink_props.{s}.get)(boink_s, boink_env, boink_d)", .{segs[0]}), segs[1..]);
    }

    /// `bindRead`'s update: `(boink_props.root.over)(s, boink_env, boink_d, |boink_v| ...)`.
    /// The value at the path becomes `boink_f(old)`, or `put` when it is given.
    fn bindOver(g: *Gen, s: []const u8, segs: []const []const u8, put: ?[]const u8) ![]const u8 {
        const head = try g.print("(boink_props.{s}.over)({s}, boink_env, boink_d, ", .{ segs[0], s });
        if (segs.len == 1) return g.print("{s}{s})", .{ head, if (put) |p| try g.print("|_| {s}", .{p}) else "boink_f" });
        const new = put orelse try g.print("boink_f({s})", .{try g.joinPath("boink_v", segs[1..])});
        const up = try g.pathUpdate("boink_v", segs[1..], try Buf.of(g.a, new));
        return g.print("{s}|boink_v| {s})", .{ head, up.text.items });
    }

    /// `writerOf` in a route file (RT2): the lens reads and writes through the binds' `Scope`s
    /// (their places are where the router keeps the state), with the env and depth of the
    /// handler's call. A group writes its paths one after the other, in one write.
    fn bindWriterOf(g: *Gen, o: *Buf, w: AtWriter, k: u32, depth: usize) E!void {
        const tabs = "\t\t\t\t\t\t\t\t";
        if (!w.group) {
            const segs = w.segs[0];
            try o.f(g.a, "Writer.of(boink_io, {d}, Lens.new(|boink_s| {s}, |boink_s, boink_f| {s}))", .{ k, try g.bindRead(segs), try g.bindOver("boink_s", segs, null) });
            return;
        }
        var rec: std.ArrayList(u8) = .empty;
        try rec.appendSlice(g.a, "{ ");
        for (w.segs, w.fields, 0..) |sg, f, x| try rec.print(g.a, "{s}{s}: {s}", .{ if (x > 0) ", " else "", f, try g.bindRead(sg) });
        try rec.appendSlice(g.a, " }");
        const t = tabs[0..depth];
        try o.f(g.a, "Writer.of(\n{s}\tboink_io,\n{s}\t{d},\n{s}\tLens.new(\n", .{ t, t, k, t });
        try o.f(g.a, "{s}\t\t|boink_s| {s},\n", .{ t, rec.items });
        try o.f(g.a, "{s}\t\t|boink_s, boink_f| {{\n{s}\t\t\tboink_g = boink_f({s})\n", .{ t, t, rec.items });
        var cur: []const u8 = "boink_s";
        for (w.segs, w.fields, 0..) |sg, f, x| {
            const nv = try g.print("boink_s{d}", .{x + 1});
            try o.f(g.a, "{s}\t\t\t{s} = {s}\n", .{ t, nv, try g.bindOver(cur, sg, try g.print("boink_g.{s}", .{f})) });
            cur = nv;
        }
        try o.f(g.a, "{s}\t\t\t{s}\n", .{ t, cur });
        try o.f(g.a, "{s}\t\t}},\n{s}\t),\n{s})", .{ t, t, t });
    }

    const ModeInfo = struct { mode: u8, word: []const u8 };

    const Written = struct { places: std.ArrayList(Place) = .empty, all: bool = false, select: bool = false };

    fn written(g: *Gen, leaves: []const Leaf, out: *Written) E!void {
        for (leaves) |lf| switch (lf.kind) {
            .write => |w| if (try g.place(w.target.root, w.target.path)) |p| try out.places.append(g.a, p),
            .model => out.all = true,
            .drop => |t| if (try g.place(t.root, &.{})) |p| try out.places.append(g.a, p),
            .select => out.select = true,
        };
    }

    /// The handler is in an item and writes the list of its innermost each (mode 1).
    fn writesOwnList(g: *Gen, body: *const Body) E!bool {
        const id = g.innermostEach() orelse return false;
        var w: Written = .{};
        try g.written(body.leaves, &w);
        for (w.places.items) |p| if (p.eql(g.eaches.items[id].src)) return true;
        return false;
    }

    /// The write mode of a handler (5.6).
    fn inferMode(g: *Gen, body: *const Body, pos: u32) E!ModeInfo {
        var w: Written = .{};
        try g.written(body.leaves, &w);
        if (w.select) {
            if (body.leaves.len != 1 or !body.flat) return g.fail(pos, "SELECT", "`select` is a handler of its own: it writes the selection, with mode 3.", .{});
            return .{ .mode = 3, .word = "select" };
        }
        if (g.each_stack.items.len > 0) {
            const info = g.eaches.items[g.each_stack.items[g.each_stack.items.len - 1]];
            for (w.places.items) |p| if (p.eql(info.src)) return .{ .mode = 1, .word = "list" };
            return .{ .mode = 0, .word = "item" };
        }
        if (w.all) return .{ .mode = 0, .word = "full" };
        // No quiet mode (W7): a root write of no list an each shows or a key reads gets mode 0,
        // and its sets say what it wakes; they miss the keys of every list.
        var no_list = true;
        for (w.places.items) |p| switch (p.root) {
            .field => |fname| if (inList(g.source_fields.items, fname) or inList(g.key_fields.items, fname)) {
                no_list = false;
            },
            else => no_list = false,
        };
        if (no_list) return .{ .mode = 0, .word = "no list" };
        // Shape: every statement is `xs = xs.op(args)`, xs an each source.
        if (!body.flat) return .{ .mode = 0, .word = "full" };
        for (body.leaves) |lf| {
            if (lf.kind != .write) return .{ .mode = 0, .word = "full" };
            const wr = lf.kind.write;
            // A snippet name can be the name of another field than the one it stands for.
            const named = for (w.places.items) |p| {
                if (p.root == .field and p.path.len == 0 and std.mem.eql(u8, p.root.field, wr.target.root)) break true;
            } else false;
            if (!named or wr.target.path.len != 0 or !inList(g.source_fields.items, wr.target.root)) return .{ .mode = 0, .word = "full" };
            const t = wr.rhs.toks;
            const buf = wr.rhs.buf;
            if (t.len < 5 or !isWord(buf, t[0], wr.target.root) or t[1].kind != .dot or t[2].kind != .lower or t[3].kind != .lparen)
                return .{ .mode = 0, .word = "full" };
            if (!inList(&shape_ops, buf[t[2].start..t[2].end])) return .{ .mode = 0, .word = "full" };
            if (lex.matching(t, 3) != t.len - 1) return .{ .mode = 0, .word = "full" };
            if (t.len > 5) {
                const args = wr.rhs.sub(t[4 .. t.len - 1]);
                if (try g.usesName(args, wr.target.root)) return .{ .mode = 0, .word = "full" };
            }
        }
        return .{ .mode = 4, .word = "shape" };
    }

    /// `sub`: the handler of a subscription (its op has no labels; no edit reports).
    /// `value`: a subscription's `event` expression (schema `Sub.value`), or null for an
    /// element's handler.
    ///
    /// `pre`: the `bind:` of the same event on `el` (FM2, EV G2). The bind's write and the handler
    /// are one act, the write first, so the body sees the written value. The handler's
    /// analyses (write set, mode, edits, arms) see the leaves of both.
    ///
    /// `syn` (FM3): leaves boink makes that run first in the act (`syn.pre`), or with no
    /// attribute (`at` null) the act's own body (`syn.body`).
    fn handler(g: *Gen, at_: ?*const parse.Attr, el: *const parse.Element, event: []const u8, value: ?[]const u8, pre: ?*const parse.Attr, syn: Syn) E!HRef {
        const sub = value != null;
        const before = g.scope.items.len;
        // The act's place: the attribute's body, or what boink made (FM3).
        const pos = if (at_) |x| x.value.expr.span.start else syn.pos;
        // KE1: the typed event of an element handler (`onkeydown`: an `Html.KeyEvent`). EV1:
        // its second decoder when the body reads a field of `when_read` (`e.samples`).
        // FM10: a checkbox's or a radio's `onchange` is a `Bool` (`eventValueOn`).
        var typed = if (at_ == null or sub or g.attrKind(at_.?.*) == .bind) null else g.opts.schema.eventValueOn(event, el.tag.text(g.src), try g.statics(el));
        var samples = false;
        if (typed) |t| if (at_.?.param) |p| {
            const at = at_.?;
            const name = p.text(g.src);
            if (!std.mem.eql(u8, name, "_")) {
                try g.checkTyped(t, name, at.value.expr.toks);
                if (t.when_read) |wr| if ((wr.events.len == 0 or inList(wr.events, event)) and g.readsWhen(wr, name, at.value.expr.toks)) {
                    const chosen = try g.a.create(schemam.EventValue);
                    chosen.* = t.*;
                    chosen.value = wr.value;
                    typed = chosen;
                    samples = true;
                };
            }
        };
        g.cur_typed = typed;
        defer g.cur_typed = null;
        if (pre) |pa| try g.pushParam(pa, "", false);
        if (at_) |at| try g.pushParam(at, value orelse if (typed) |t| t.value else "", false);
        // A body boink made with the `Ctx` (the focus effect of a form) names it `boink_c`.
        if (at_ == null and syn.ctx) try g.scope.append(g.a, .{ .name = syn_ctx, .kind = .{ .ctx = if (g.opts.route != null) null else g.innermostEach() } });
        defer g.scope.shrinkRetainingCapacity(before);
        const body = if (at_) |at| try g.handlerBody(at, el) else syn.body.?;
        const pbody: ?Body = if (pre) |pa| try g.handlerBody(pa, el) else syn.pre;
        // What the analyses see: the bind's write first, then the handler's leaves and runs.
        var an = body;
        if (pbody) |pb| {
            const nl = pb.leaves.len;
            const leaves = try g.a.alloc(Leaf, nl + body.leaves.len);
            @memcpy(leaves[0..nl], pb.leaves);
            for (body.leaves, 0..) |lf, k| {
                leaves[nl + k] = lf;
                leaves[nl + k].run += @intCast(pb.runs.len);
            }
            const runs = try g.a.alloc(BodyRun, pb.runs.len + body.runs.len);
            @memcpy(runs[0..pb.runs.len], pb.runs);
            for (body.runs, 0..) |r, k| runs[pb.runs.len + k] = .{ .first = r.first + @as(u32, @intCast(nl)), .len = r.len, .arm = r.arm };
            an.leaves = leaves;
            an.runs = runs;
            an.flat = body.flat and pb.flat;
        }
        const deps = try g.writeSet(an.leaves);
        // Its `ctx.at` tasks: their writers and the tokens of the writer list (X2).
        const ats = try g.atSites(&body);
        g.cur_at = ats.sites;
        defer g.cur_at = &.{};
        // The lists it changes only by edits it reports (W5): their labels get `=`, and
        // the labels follow the event in the op's `a` (the host then ignores `b`).
        var edits: []const []const u8 = &.{};
        var labels: []const u8 = "";
        if (!sub) {
            edits = try g.editLists(&an);
            if (edits.len > 0) labels = try g.labelsOf(deps);
            if (labels.len == 0) edits = &.{};
        }
        g.cur_edits = edits;
        defer g.cur_edits = &.{};
        if (!sub) try g.noteMaps(&an, edits);
        // V's run reports (docs/BOINK_RUN_WRITES.md 3.2, 15), with `Options.arm_reports`.
        const arms = if (sub) null else try g.armTokens(&an, deps, edits.len > 0);
        // An act with the `Ctx` (an edit report, an effect, a `Ctx` parameter) is in the table
        // with the `Ctx`, and reports its arms itself. Any other act is pure, so `TestHost` runs
        // it: with arms it returns its mask too, and the op's act reports it (V2, 15.1).
        const with = edits.len > 0 or (if (at_) |at| g.needsCtx(at, &body) else body.effect or syn.ctx);
        if (edits.len > 0 or (arms != null and with)) g.uses_ctx = true;
        g.table = if (with) .acts_with else .acts;
        g.r_counter = 0;
        g.e_counter = 0;
        // JF5: an act in a `{#match}` case first tests that the case is still its own.
        g.act_guard = g.case_stack.items.len > 0;
        defer g.act_guard = false;
        const pair = arms != null and !with;
        const blk = if (g.act_guard) try g.guardAct(try g.renderBody(&body, if (pbody) |*pb| pb else null, arms != null, with), pair) else try g.renderBody(&body, if (pbody) |*pb| pb else null, arms != null, with);
        var mode: u8 = undefined;
        var what: []const u8 = undefined;
        const directive = if (at_) |at| (if (g.attrKind(at.*) == .bind) try g.print("{s}:{s} ({s})", .{ at.prefix, at.arg.text(g.src), event }) else event) else syn.what;
        const amode: Mode = if (at_) |at| modeOf(at.*, g.src) else .none;
        switch (amode) {
            .none => {
                const mi = try g.inferMode(&an, pos);
                mode = mi.mode;
                what = try g.print("{s}, {s}", .{ directive, mi.word });
            },
            .shape, .full => {
                mode = switch (amode) {
                    .shape => 4,
                    // In an item, a write of its own list: the origin is the list, as without `|full` (EL1).
                    else => if (try g.writesOwnList(&an)) 1 else 0,
                };
                what = try g.print("{s}|{s}", .{ directive, @tagName(amode) });
            },
        }
        const drop_self = amode == .none and try g.onlyDropsSelf(&an);
        if (drop_self) what = try g.print("{s}, drop self", .{what});
        // The handler modifiers (JF4); `checkMods` refused them where the target cannot honor them.
        const prevent = if (at_) |at| hasMod(at.*, g.src, "prevent") else false;
        const stop = if (at_) |at| hasMod(at.*, g.src, "stop") else false;
        const capture = if (at_) |at| hasMod(at.*, g.src, "capture") else false;
        const lock = if (at_) |at| hasMod(at.*, g.src, "lock") else false;
        if (prevent) what = try g.print("{s}, prevent", .{what});
        if (stop) what = try g.print("{s}, stop", .{what});
        if (capture) what = try g.print("{s}, capture", .{what});
        if (lock) what = try g.print("{s}, lock", .{what});
        if (samples) what = try g.print("{s}, samples", .{what});
        // The event with its labels: `click =rows next_id seed`.
        var ev = event;
        if (edits.len > 0) {
            var o: std.ArrayList(u8) = .empty;
            try o.appendSlice(g.a, event);
            var it = std.mem.splitScalar(u8, labels, ' ');
            while (it.next()) |l| {
                try o.append(g.a, ' ');
                if (inList(edits, l)) try o.append(g.a, '=');
                try o.appendSlice(g.a, l);
            }
            ev = o.items;
            what = try g.print("{s}, edits {s}", .{ what, try std.mem.join(g.a, " ", edits) });
        }
        // With writer tokens the labels are in `a` too: the host reads `b` only when the
        // event has none (`click busy >/hits`; `/` for all; none for a handler that writes
        // nothing). A subscription's tokens lead its `b` (`lowerSub`).
        if (ats.tokens.len > 0 and !sub) {
            var o: std.ArrayList(u8) = .empty;
            try o.appendSlice(g.a, ev);
            if (edits.len == 0 and deps != 0) {
                const ls = try g.labelsOf(deps);
                if (ls.len == 0) try o.appendSlice(g.a, " /") else try o.print(g.a, " {s}", .{ls});
            }
            try o.print(g.a, " {s}", .{ats.tokens});
            ev = o.items;
        }
        try g.ex_handlers.append(g.a, .{ .pos = pos, .what = what, .deps = deps });
        if (at_ != null) try g.explainLeaves(&body, pos, arms != null);
        if (pbody) |*pb| if (pre) |pa| try g.ex_handlers.append(g.a, .{ .pos = pa.value.expr.span.start, .what = try g.print("{s}:{s} ({s}), merged into the handler", .{ pa.prefix, pa.arg.text(g.src), event }), .deps = try g.writeSet(pb.leaves) });
        if (with) {
            try g.addImport("import core.Ctx");
            const idx = try g.addArm(&g.acts_with, false, pos, what, blk.lines.items, blk.result);
            if (mode != 0 and g.component) g.acts_with.items[idx].modes = try g.bindModes(deps);
            return .{ .event = ev, .mode = mode, .idx = idx, .with = true, .deps = deps, .drop_self = drop_self, .arms = arms orelse "", .writers = ats.tokens, .prevent = prevent, .stop = stop, .capture = capture, .samples = samples, .lock = lock };
        }
        const idx = try g.addArm(&g.acts, false, pos, what, blk.lines.items, blk.result);
        if (mode != 0) g.acts.items[idx].modes = try g.bindModes(deps);
        if (arms != null) {
            g.acts.items[idx].mask = true;
            g.acts.items[idx].pair = g.act_guard;
            g.acts_mask = true;
        }
        return .{ .event = ev, .mode = mode, .idx = idx, .with = false, .deps = deps, .drop_self = drop_self, .arms = arms orelse "", .prevent = prevent, .stop = stop, .capture = capture, .samples = samples, .lock = lock };
    }

    /// `xs = xs.op(args)` with `xs` a model field and `op` an edit, or `xs = []`; null for
    /// any other write. The arguments may not read `xs` (the list is written in place).
    fn editForm(g: *Gen, w: Write) E!?EditForm {
        const t = w.target;
        if (t.path.len != 0) return null;
        const r = g.resolve(t.root) orelse return null;
        if (r != .field) return null;
        const toks = w.rhs.toks;
        const buf = w.rhs.buf;
        if (toks.len == 2 and toks[0].kind == .lbrack and toks[1].kind == .rbrack) return .{ .op = .clear, .args = &.{} };
        if (toks.len < 5 or !isWord(buf, toks[0], t.root) or toks[1].kind != .dot or toks[2].kind != .lower or toks[2].effect or toks[3].kind != .lparen) return null;
        if (lex.matching(toks, 3) != toks.len - 1) return null;
        const op = std.meta.stringToEnum(EditOp, buf[toks[2].start..toks[2].end]) orelse return null;
        if (op == .clear) return null;
        var args: std.ArrayList(Code) = .empty;
        var i: usize = 4;
        const end = toks.len - 1;
        while (i < end) {
            // A lambda's parameters (`|r, i| ...`) hold commas of their own.
            var from = i;
            if (toks[i].kind == .pipe) {
                from += 1;
                while (from < end and toks[from].kind != .pipe) from += 1;
            }
            const comma = lex.findTop(toks[0..end], from, .comma) orelse end;
            if (comma == i) return null;
            try args.append(g.a, w.rhs.sub(toks[i..comma]));
            i = comma + 1;
        }
        if (args.items.len != op.arity()) return null;
        for (args.items) |c| if (try g.usesName(c, t.root)) {
            if (op.isTry()) return g.fail(t.pos, "STATEMENT", "`{s} = {s}.{s}(...)`: its arguments may not read `{s}`, which the statement writes in place.", .{ t.root, t.root, @tagName(op), t.root });
            return null;
        };
        return .{ .op = op, .args = args.items };
    }

    /// IL1: the host applies an `update` or `set` report with no keys call (it refreshes the
    /// named items), so the statement reports only when it changes no key of a stored each
    /// over `field`: `xs.update(i, |t| { ..t, f: e })` with no `f` that such a key reads, and
    /// no key of the whole item. A `set`, or another function, may change any key.
    fn keepsKeys(g: *Gen, field: []const u8, ef: EditForm) bool {
        if (ef.op != .update and ef.op != .set) return true;
        const fields: ?[]const []const u8 = if (ef.op == .update) g.updatedFields(ef.args[1]) else null;
        for (g.eaches.items) |e| {
            if (!g.isStoredEach(e) or !std.mem.eql(u8, e.src.root.field, field)) continue;
            const fs = fields orelse return false;
            if (e.key_whole) return false;
            for (fs) |f| if (inList(e.key_item.items, f)) return false;
        }
        return true;
    }

    /// The fields that the function `|t| { ..t, f: e, g: e }` writes; null for another form.
    fn updatedFields(g: *Gen, c: Code) ?[]const []const u8 {
        const t = c.toks;
        const buf = c.buf;
        if (t.len < 9 or t[0].kind != .pipe or t[1].kind != .lower or t[2].kind != .pipe or t[3].kind != .lbrace) return null;
        if ((lex.matching(t, 3) orelse return null) != t.len - 1) return null;
        const param = buf[t[1].start..t[1].end];
        if (t[4].kind != .dotdot or t[5].kind != .lower or !std.mem.eql(u8, buf[t[5].start..t[5].end], param) or t[6].kind != .comma) return null;
        var out: std.ArrayList([]const u8) = .empty;
        var i: usize = 7;
        const end = t.len - 1;
        while (i < end) {
            const comma = lex.findTop(t[0..end], i, .comma) orelse end;
            if (comma < i + 3 or t[i].kind != .lower or t[i + 1].kind != .colon) return null;
            out.append(g.a, buf[t[i].start..t[i].end]) catch return null;
            i = comma + 1;
        }
        return out.items;
    }

    /// The lists a root handler changes only by edits it reports (W5): fields that a stored
    /// each shows, written by at least one edit statement and by no other leaf (wherever it is
    /// in the body). None in an item, a component, or a handler that writes `model`; at most
    /// one (ED1b).
    fn editLists(g: *Gen, body: *const Body) E![]const []const u8 {
        if (g.component or g.each_stack.items.len > 0) return &.{};
        var good: std.ArrayList([]const u8) = .empty;
        var bad: std.ArrayList([]const u8) = .empty;
        for (body.leaves) |lf| switch (lf.kind) {
            .write => |w| {
                const p = try g.place(w.target.root, w.target.path) orelse continue;
                if (p.root != .field) continue;
                // PF3: a map reports only for an item type boink can compare (`mapWhy`).
                const keeps = if (try g.editForm(w)) |ef| g.keepsKeys(p.root.field, ef) and ((ef.op != .map and ef.op != .map_with_index) or try g.mapWhy(p.root.field) == null) else false;
                if (keeps) try good.append(g.a, p.root.field) else try bad.append(g.a, p.root.field);
            },
            .model => return &.{},
            else => {},
        };
        var out: std.ArrayList([]const u8) = .empty;
        for (good.items) |f| if (!inList(bad.items, f) and inList(g.stored_fields.items, f) and !inList(out.items, f)) try out.append(g.a, f);
        // ED1b: a report names no list (the engine applies the reports of a handler to each
        // each of its `=` lists), so one list only reports: the first in source order. The
        // edits of another list are plain writes, and that list reconciles in full by its keys.
        if (out.items.len > 1) out.shrinkRetainingCapacity(1);
        return out.items;
    }

    /// An edit statement (W5). With a report (its list is in `cur_edits`): the report,
    /// `Ctx.edit!(boink_ctx, op, nums)`, and the write, only when the edit changes the list.
    /// Without one: a `swap`, `insert`, `update` or `set` (a `Try` in Roc) with its bounds
    /// checked; null for the others, which are written as any write.
    fn renderEdit(g: *Gen, w: Write, ef: EditForm, p: Place, luses: []const lex.Use, h: *Hoist) E!?[]Buf {
        const x = w.target.root;
        const report = inList(g.cur_edits, x);
        if (!report and !ef.op.isTry()) return null;
        const mv = mvar;
        var lines: std.ArrayList(Buf) = .empty;
        g.e_counter += 1;
        const n = g.e_counter;
        const old = try g.readPlace(p, mv);
        // The index argument (and `swap`'s second), bound once: the guard, the report and the write read it.
        const iv = try g.print("boink_i{d}", .{n});
        const jv = try g.print("boink_j{d}", .{n});
        switch (ef.op) {
            .drop_at, .swap, .insert, .update, .set => try lines.append(g.a, try g.bindSubst(iv, ef.args[0], luses, x, h)),
            else => {},
        }
        if (ef.op == .swap) try lines.append(g.a, try g.bindSubst(jv, ef.args[1], luses, x, h));
        var rep: Buf = .{};
        var write: Buf = .{};
        var cond: []const u8 = "";
        switch (ef.op) {
            .append, .prepend, .clear => {
                try rep.f(g.a, "Ctx.edit!(boink_ctx, \"{s}\", \"{s}\")", .{ if (ef.op == .clear) "clear" else @tagName(ef.op), if (ef.op == .clear) "" else "1" });
                write = try g.writePlace(mv, p, try g.subst(w.rhs, luses, x, true, h), ef.op != .clear);
            },
            .concat => {
                const ev = try g.print("boink_e{d}", .{n});
                try lines.append(g.a, try g.bindSubst(ev, ef.args[0], luses, x, h));
                try rep.f(g.a, "Ctx.edit!(boink_ctx, \"append\", {s}.len().to_str())", .{ev});
                write = try g.writePlace(mv, p, try Buf.of(g.a, try g.print("{s}.concat({s})", .{ x, ev })), true);
            },
            .drop_at => {
                cond = try g.print("{s} < {s}.len()", .{ iv, old });
                try rep.f(g.a, "Ctx.edit!(boink_ctx, \"remove\", {s}.to_str())", .{iv});
                write = try g.writePlace(mv, p, try Buf.of(g.a, try g.print("{s}.drop_at({s})", .{ x, iv })), true);
            },
            .swap => {
                const nv = try g.print("boink_n{d}", .{n});
                try lines.append(g.a, try Buf.of(g.a, try g.print("{s} = {s}.len()", .{ nv, old })));
                cond = try g.print("{s} < {s} and {s} < {s}", .{ iv, nv, jv, nv });
                try rep.f(g.a, "Ctx.edit!(boink_ctx, \"swap\", \"${{{s}.to_str()}} ${{{s}.to_str()}}\")", .{ iv, jv });
                write = try g.writePlace(mv, p, try Buf.of(g.a, try g.print("boink_edited({s}.swap({s}, {s}))", .{ x, iv, jv })), true);
                g.used_list = true;
            },
            .map, .map_with_index, .keep_if, .drop_if => {
                // PF3: the core walk writes the list and reports (`Ctx.edit_map!`,
                // `Ctx.edit_keep_if!`). The list is taken out of the model first, so the walk
                // holds its one reference and writes it in place.
                const lv = try g.print("boink_l{d}", .{n});
                const fv = try g.print("boink_f{d}", .{n});
                const fun = try g.subst(ef.args[0], luses, x, true, h);
                if (ef.op == .map or ef.op == .drop_if) {
                    var bf: Buf = .{};
                    try bf.f(g.a, "{s} = ", .{fv});
                    try bf.buf(g.a, fun);
                    try lines.append(g.a, bf);
                }
                try lines.append(g.a, try Buf.of(g.a, try g.print("{s} = {s}", .{ lv, old })));
                try lines.append(g.a, try g.assign(try g.rootSet(mv, x, try Buf.of(g.a, "[]"))));
                var walk: Buf = .{};
                switch (ef.op) {
                    .map => try walk.f(g.a, "Ctx.edit_map!(boink_ctx, {s}, |boink_it, _| {s}(boink_it), boink_same_{s})", .{ lv, fv, x }),
                    .map_with_index => {
                        try walk.f(g.a, "Ctx.edit_map!(boink_ctx, {s}, ", .{lv});
                        try walk.buf(g.a, fun);
                        try walk.f(g.a, ", boink_same_{s})", .{x});
                    },
                    .keep_if => {
                        try walk.f(g.a, "Ctx.edit_keep_if!(boink_ctx, {s}, ", .{lv});
                        try walk.buf(g.a, fun);
                        try walk.s(g.a, ")");
                    },
                    else => try walk.f(g.a, "Ctx.edit_keep_if!(boink_ctx, {s}, |boink_it| !{s}(boink_it))", .{ lv, fv }),
                }
                if ((ef.op == .map or ef.op == .map_with_index) and !inList(g.map_fields.items, x)) try g.map_fields.append(g.a, x);
                write = try g.rootSet(mv, x, walk);
            },
            .insert, .update, .set => {
                cond = try g.print("{s} {s} {s}.len()", .{ iv, if (ef.op == .insert) "<=" else "<", old });
                if (ef.op == .insert)
                    try rep.f(g.a, "Ctx.edit!(boink_ctx, \"insert\", \"${{{s}.to_str()}} 1\")", .{iv})
                else
                    try rep.f(g.a, "Ctx.edit!(boink_ctx, \"update\", {s}.to_str())", .{iv});
                var rhs: Buf = .{};
                try rhs.f(g.a, "boink_edited({s}.{s}({s}, ", .{ x, @tagName(ef.op), iv });
                try rhs.buf(g.a, try g.subst(ef.args[1], luses, x, true, h));
                try rhs.s(g.a, "))");
                write = try g.writePlace(mv, p, rhs, true);
                g.used_list = true;
            },
        }
        // The reads first: the lines above and the write use their locals.
        var out: std.ArrayList(Buf) = .empty;
        try out.appendSlice(g.a, h.lines.items);
        try out.appendSlice(g.a, lines.items);
        if (cond.len == 0) {
            if (report and rep.text.items.len > 0) try out.append(g.a, rep);
            try out.append(g.a, try g.assign(write));
            return out.items;
        }
        // Out of range, the list stays as it was: no report, no write.
        var blk: Buf = .{};
        try blk.f(g.a, "if {s} {{\n", .{cond});
        if (report) try g.indented(&blk, rep);
        try g.indented(&blk, try g.assign(write));
        try blk.s(g.a, "}");
        try out.append(g.a, blk);
        return out.items;
    }

    /// `name = <code>`, its template names read as `subst` does.
    fn bindSubst(g: *Gen, name: []const u8, c: Code, luses: []const lex.Use, exclude: []const u8, h: *Hoist) E!Buf {
        var l: Buf = .{};
        try l.f(g.a, "{s} = ", .{name});
        try l.buf(g.a, try g.subst(c, luses, exclude, true, h));
        return l;
    }

    /// Drop self (docs/BOINK_WRITES.md 3.3): every leaf, also under an `if` or a `match`, is
    /// `drop(x)` with `x` the item of the innermost `{#each}`, the body calls no effect, and the
    /// source is a path, not a derived list (5.12): so the item's index is its index in the
    /// stored list. Not when the key reads the list (`key_list`, EL1): every key changes.
    fn onlyDropsSelf(g: *Gen, body: *const Body) E!bool {
        const id = g.innermostEach() orelse return false;
        const info = g.eaches.items[id];
        if (info.keep != null or info.win != null or info.key_list or body.effect or body.leaves.len == 0) return false;
        for (body.leaves) |lf| switch (lf.kind) {
            // A snippet name can be the name of this item and stand for another.
            .drop => |t| {
                if (!std.mem.eql(u8, t.root, info.item_name) or t.path.len != 0) return false;
                const p = (try g.place(t.root, &.{})) orelse return false;
                if (p.root != .item or p.root.item != id) return false;
            },
            else => return false,
        };
        return true;
    }

    /// The write set of each run of `body`: the base (the runs of its own group) and the
    /// arms in order. Null when the act cannot report (no arm and no reported edit, more
    /// than 58 arms, a set of all). `edits`: the act reports edits, so it gets the base
    /// report with no arm too (the engine trusts "no edit report" only after it, 3.4).
    fn runSets(g: *Gen, body: *const Body, edits: bool) E!?struct { base: u64, arms: []u64 } {
        var base: u64 = 0;
        var arms: std.ArrayList(u64) = .empty;
        for (body.runs) |r| {
            const set = try g.writeSet(body.leaves[r.first .. r.first + r.len]);
            if (set == ALL_FIELDS) return null;
            if (r.arm == null) base |= set else try arms.append(g.a, set);
        }
        if ((arms.items.len == 0 and !edits) or arms.items.len > 58) return null;
        return .{ .base = base, .arms = arms.items };
    }

    /// The V tokens of the op (`#b<base> #<arm 0> ...`, BOINK_RUN_WRITES 3.2), or null.
    fn armTokens(g: *Gen, body: *const Body, deps: u64, edits: bool) E!?[]const u8 {
        // The view lowering (DVUI) has no op `b` for the tokens (`Template.lower` gives an `On`
        // an empty `b`), so the engine has no arm table and takes the static set: no arm report.
        // Its host forwards kind 10 (SW1), so the edit reports reach the engine (BOINK_RUN_WRITES Q5).
        if (!g.opts.arm_reports or g.component or g.viewLowering() or deps == ALL_FIELDS) return null;
        const rs = try g.runSets(body, edits) orelse return null;
        var o: std.ArrayList(u8) = .empty;
        try o.print(g.a, "#b{d}", .{rs.base});
        for (rs.arms) |m| try o.print(g.a, " #{d}", .{m});
        return o.items;
    }

    /// The `write`, `arm` and `rest` rows of `boink explain` (and the hover): each leaf of a
    /// body with more than one; when the act reports (`reports`, BOINK_RUN_WRITES 3.2), each
    /// arm (a run of a nested group) with its set and the base (`rest`, at the handler `pos`):
    /// the sets the engine joins at run time.
    fn explainLeaves(g: *Gen, body: *const Body, pos: u32, reports: bool) E!void {
        if (body.toks.len == 0) return;
        const tk = body.toks;
        if (!reports) {
            if (body.leaves.len > 1) for (body.leaves) |lf| {
                const s0 = tk[lf.first].start;
                try g.ex_leaves.append(g.a, .{ .pos = lf.pos, .len = tk[lf.end - 1].end - s0, .kind = "write", .what = try g.shortText(body.buf[s0..tk[lf.end - 1].end]), .deps = try g.writeSet(&.{lf}) });
            };
            return;
        }
        var base: u64 = 0;
        for (body.runs) |r| if (r.arm == null) {
            base |= try g.writeSet(body.leaves[r.first .. r.first + r.len]);
        };
        var any_arm = false;
        for (body.runs) |r| if (r.arm != null) {
            any_arm = true;
        };
        if (any_arm) try g.ex_leaves.append(g.a, .{ .pos = pos, .kind = "rest", .what = "", .deps = base });
        if (body.leaves.len > 1) for (body.leaves) |lf| {
            const s0 = tk[lf.first].start;
            const e0 = tk[lf.end - 1].end;
            try g.ex_leaves.append(g.a, .{ .pos = lf.pos, .len = e0 - s0, .kind = "write", .what = try g.shortText(body.buf[s0..e0]), .deps = try g.writeSet(&.{lf}) });
        };
        for (body.runs) |r| {
            const arm = r.arm orelse continue;
            const first = body.leaves[r.first];
            const last = body.leaves[r.first + r.len - 1];
            const s0 = tk[first.first].start;
            try g.ex_leaves.append(g.a, .{ .pos = first.pos, .len = tk[last.end - 1].end - s0, .kind = "arm", .what = try g.print("{d}", .{arm}), .deps = try g.writeSet(body.leaves[r.first .. r.first + r.len]) });
        }
    }

    /// The mask of the write modes of a component's handler with write set `deps` (CB1): the
    /// `modes` of each bindable prop it writes, ANDed (`boink_props.a.modes`,
    /// `boink_props.a.modes.bitwise_and(boink_props.b.modes)`); a write of all: every one.
    /// null: it writes none, or not in a component (no mask).
    fn bindModes(g: *Gen, deps: u64) E!?[]const u8 {
        if (!g.component or deps == 0) return null;
        var o: std.ArrayList(u8) = .empty;
        for (g.fields) |fl| if (g.writesBind(deps, fl.name)) {
            if (o.items.len == 0) try o.print(g.a, "boink_props.{s}.modes", .{fl.name}) else try o.print(g.a, ".bitwise_and(boink_props.{s}.modes)", .{fl.name});
        };
        return if (o.items.len == 0) null else o.items;
    }

    /// Write set `deps` has a path of the bindable prop `name` (the path's first segment is
    /// the name), or a bit past the label table (all).
    fn writesBind(g: *const Gen, deps: u64, name: []const u8) bool {
        var x = deps;
        while (x != 0) : (x &= x - 1) {
            const k = @ctz(x);
            if (k >= g.paths.items.len) return true;
            const q = g.paths.items[k];
            if (std.mem.eql(u8, q[0 .. std.mem.indexOfAny(u8, q, ".[#") orelse q.len], name)) return true;
        }
        return false;
    }

    /// `boink_on("click", 0, 5)`: the attribute of a handler in the view.
    fn hrefText(g: *Gen, h: HRef) ![]const u8 {
        return g.hrefEvent(h, h.event);
    }

    fn hrefEvent(g: *Gen, h: HRef, event: []const u8) ![]const u8 {
        const mode = h.mode | @as(u8, if (h.drop_self) 8 else 0) | @as(u8, if (h.window) 16 else 0);
        // The handler modifiers (JF4): mode bits 32 (prevent) and 64 (stop); EV1: 128
        // (capture), 256 (samples) and 512 (lock).
        const flags = @as(u16, if (h.prevent) 32 else 0) | @as(u16, if (h.stop) 64 else 0) | @as(u16, if (h.capture) 128 else 0) | @as(u16, if (h.samples) 256 else 0) | @as(u16, if (h.lock) 512 else 0);
        // In a component (AW6.3) the mode is masked by the `modes` of the bindable props the
        // handler writes (CB1, `bindModes`, a `U8`); mode 0 needs no mask. The modifiers are
        // not write modes: they go past the mask.
        const bm = if (mode == 0) null else try g.bindModes(h.deps);
        const masked = if (bm) |m| (if (flags == 0) try g.print("U8.bitwise_and({d}, {s}).to_u16()", .{ mode, m }) else try g.print("U16.bitwise_or(U8.bitwise_and({d}, {s}).to_u16(), {d})", .{ mode, m, flags })) else try g.print("{d}", .{mode | flags});
        // A handler in an await part: its table takes the part values (AW3).
        const part = if (h.with) g.acts_with.items[h.idx].part else g.acts.items[h.idx].part;
        if (part) |p| {
            const vs = try g.print("{s}{s}", .{ g.partSp(), try g.partArgs(try g.partChain(p)) });
            if (h.with) return g.print("On(\"{s}\", {s}, With(|boink_m, boink_env, boink_d, boink_ev, boink_ctx| boink_acts_with_p{d}!({d}, {s}, boink_m, boink_env, boink_d, boink_ev, boink_ctx)))", .{ event, masked, p, h.idx, vs });
            return g.print("On(\"{s}\", {s}, Pure(|boink_m, boink_env, boink_d, boink_ev| boink_acts_p{d}({d}, {s}, boink_m, boink_env, boink_d, boink_ev){s}))", .{ event, masked, p, h.idx, vs, if (g.acts_mask) ".0" else "" });
        }
        const cn = g.cnArg();
        if (h.with and g.component) return g.print("boink_on_with(boink_step, boink_props, {s}\"{s}\", {s}, {d})", .{ cn, event, masked, h.idx });
        if (h.with) return g.print("boink_on_with({s}\"{s}\", {d}, {d})", .{ cn, event, @as(u16, mode) | flags, h.idx });
        if (g.component) return g.print("boink_on(boink_step, boink_props, {s}\"{s}\", {s}, {d})", .{ cn, event, masked, h.idx });
        return g.print("boink_on({s}\"{s}\", {d}, {d})", .{ cn, event, @as(u16, mode) | flags, h.idx });
    }

    /// The event of handler `h` with its write labels in the view lowering (step DL,
    /// docs/BOINK_WRITES.md 3.1): each label absolute (`change /todos[].done`), with `=` in
    /// front of a list it changes only by edits it reports (`click =/rows /next_id`). A
    /// handler that writes all states it in a scope (`click /`): with no labels it would
    /// write only the scope.
    fn viewEvent(g: *Gen, h: HRef) ![]const u8 {
        const base = h.event[0 .. std.mem.indexOfScalar(u8, h.event, ' ') orelse h.event.len];
        const labels = try g.labelsOf(h.deps);
        // With writer tokens (X2) the labels say all the handler writes: none for nothing.
        if (h.writers.len > 0 and h.deps == 0) return g.print("{s} {s}", .{ base, h.writers });
        if (h.writers.len > 0 and labels.len == 0) return g.print("{s} / {s}", .{ base, h.writers });
        if (labels.len == 0) return if (std.mem.eql(u8, g.view_scope, "/")) base else g.print("{s} /", .{base});
        // The edit lists: the tokens of `h.event` with `=` (`handler`).
        var edits: std.ArrayList([]const u8) = .empty;
        var et = std.mem.splitScalar(u8, h.event[base.len..], ' ');
        while (et.next()) |t| if (t.len > 1 and t[0] == '=') try edits.append(g.a, t[1..]);
        var o: std.ArrayList(u8) = .empty;
        try o.appendSlice(g.a, base);
        var it = std.mem.splitScalar(u8, labels, ' ');
        while (it.next()) |l| try o.print(g.a, " {s}/{s}", .{ if (inList(edits.items, l)) "=" else "", l });
        if (h.writers.len > 0) try o.print(g.a, " {s}", .{h.writers});
        return o.items;
    }

    /// The event of a component's handler `h` with its write labels (AW14 D2): the paths of
    /// its bindable props it writes, relative and constant (`click n k`); the engine joins
    /// each to the place of its bind in the use's write base (CB1), in a branch or an await
    /// part too (LC1). null: none (it writes all or nothing, or has writer tokens, or the
    /// component has no `Binds`: `bindBits`), so it writes the label scope of the use. A component's `h.arms` is always "" (`armTokens`
    /// gives none in a component), and the engine takes the write set of an event with
    /// labels from the labels, not from the op's `b`: the spec's `.on` arm passes "" then.
    fn compEvent(g: *Gen, h: HRef) !?[]const u8 {
        if (!g.component or h.deps == ALL_FIELDS or h.deps == 0 or h.writers.len > 0) return null;
        const labels = try g.labelsOf(h.deps);
        if (labels.len == 0) return null;
        return try g.print("{s} {s}", .{ h.event, labels });
    }

    fn attrText(g: *Gen, at: AttrIR) ![]const u8 {
        return switch (at) {
            .static => |x| g.print("Static(\"{s}\", {s})", .{ x.name, x.lit }),
            .hole => |x| g.print("Hole({d}, \"{s}\", {s})", .{ x.kind, x.name, try g.tRef(x.idx) }),
            .on => |h| if (g.viewLabels() and !g.component) g.hrefEvent(h, try g.viewEvent(h)) else g.hrefEvent(h, (try g.compEvent(h)) orelse h.event),
            .call => |b| b.text.items,
        };
    }

    // ---- the view lowering (step DL): label scopes in the view ----

    /// The schema's platform lowers the view (`Schema.lowering` `.view`, DVUI): boink writes
    /// the labels into the view and no op list. A component has no labels: its place gives them.
    fn viewLowering(g: *const Gen) bool {
        return g.opts.schema.lowering == .view;
    }

    /// A part tree has labels (AW5). A component's view and parts have relative labels
    /// (AW14b): the engine joins them to the use's write base.
    fn viewLabels(g: *const Gen) bool {
        return g.viewLowering() or g.part_tree;
    }

    /// The index mark (IX1) is in every view, a component's too: its items' index holes are
    /// stale after a shift without it (in a component the mark is `# /`, all). Also in the view
    /// of an ops schema (the web), which TestHost and the server render run (C11).
    fn markLabels(g: *const Gen) bool {
        _ = g;
        return true;
    }

    /// The labels of a scope of the read set `mask` in the view: in a part tree, a node that
    /// reads nothing (only part values) has the part root's `/@part`, so a scope it is in
    /// that reads a field does not call it.
    fn partLit(g: *Gen, mask: u64) E!?[]const u8 {
        if (mask == 0 and g.part_tree) return "/@part";
        return g.scopeLit(mask);
    }

    /// The labels of a scope of the set `mask`, absolute: `/todos /dark`; `/`: all; null:
    /// it reads nothing (no scope: the one around it is wider, never wrong). In a component
    /// (AW14b) relative: `n tags`, which the engine joins to the use's write base (rule R);
    /// null for all: the use's scope around it.
    fn scopeLit(g: *Gen, mask: u64) E!?[]const u8 {
        if (mask == 0) return null;
        const labels = try g.labelsOf(mask);
        if (g.component) return if (labels.len == 0) null else labels;
        if (labels.len == 0) return "/";
        var o: std.ArrayList(u8) = .empty;
        var it = std.mem.splitScalar(u8, labels, ' ');
        while (it.next()) |l| try o.print(g.a, "{s}/{s}", .{ if (o.items.len > 0) " " else "", l });
        return o.items;
    }

    /// The labels of path labels `labels` ("": all, a component or plain view at its place).
    fn placeLit(g: *Gen, labels: []const u8) E![]const u8 {
        if (labels.len == 0) return "/";
        var o: std.ArrayList(u8) = .empty;
        var it = std.mem.splitScalar(u8, labels, ' ');
        while (it.next()) |l| try o.print(g.a, "{s}/{s}", .{ if (o.items.len > 0) " " else "", l });
        return o.items;
    }

    fn holeDeps(g: *Gen, idx: u32) u64 {
        return g.texts.items[idx].deps;
    }

    /// The scope node `n` needs in the view lowering: the union of the read sets of an
    /// element's attribute holes, and of its direct text holes when they share it (`ownTexts`
    /// false), the read set of a text hole,
    /// show or switch, the keys set of an each (a pair `keys|hole` for an each with a
    /// watched hole), the write set of a subscription, the place of a component or plain
    /// view, the read set of an await's key (AW6.1a). null: none (no hole). A direct text
    /// hole with its own scope (`ownTexts`: a part tree, AW5; holes that read different sets,
    /// SC1) is not in the element's union.
    fn viewScope(g: *Gen, n: VNode) E!?[]const u8 {
        return switch (n) {
            .el => |el| blk: {
                // A handler with a `Ctx` replies in the scope around it; the root (`/`) lets
                // its replies and tasks write all, as in the op list (a part tree, AW5; the
                // view lowering, AW6.1a: a pending part is in its await's key scope).
                // (A component has no such handler: `COMPONENT`.)
                for (el.attrs) |at| if (at == .on and at.on.with) break :blk if (g.component) null else "/";
                var m: u64 = 0;
                var names: std.ArrayList([]const u8) = .empty;
                for (el.attrs) |at| if (at == .hole) {
                    m |= g.holeDeps(at.hole.idx);
                    try names.append(g.a, at.hole.name);
                };
                if (!g.ownTexts(el)) for (el.kids) |k| if (k == .text_of) {
                    m |= g.holeDeps(k.text_of);
                    try names.append(g.a, "text");
                };
                if (names.items.len == 0) break :blk null;
                // `boink explain`: the holes of one element share one set (a hole of the
                // view has no own set).
                if (names.items.len > 1) try g.ex_scopes.append(g.a, .{ .pos = el.pos, .what = try g.print("<{s}>", .{el.tag}), .deps = m, .verb = "reads", .note = try g.print("{s} share it", .{try joinAnd(g.a, names.items)}) });
                break :blk try g.partLit(m);
            },
            .text_of => |h| g.partLit(g.holeDeps(h)),
            .show => |x| g.partLit(g.holeDeps(x.hole)),
            .key => |k| g.partLit(g.holeDeps(k.hole)),
            .switch_ => |sw| g.partLit(g.holeDeps(sw.hole)),
            .each => |e| blk: {
                const kd = g.keys.items[e.keys].deps;
                const by = e.by orelse break :blk g.partLit(kd);
                const hd = g.holeDeps(by.hole);
                // In a component one plain scope (AW14b): a pair does not cross to a child
                // (LC1), and its sides join the label scope, not the write base.
                if (g.component) break :blk g.scopeLit(kd | hd);
                const kl = (try g.scopeLit(kd)) orelse "/";
                const hl = (try g.scopeLit(hd)) orelse "/";
                // A side that is all: one plain scope of both (wider, never wrong).
                if (std.mem.eql(u8, kl, "/") or std.mem.eql(u8, hl, "/")) break :blk g.scopeLit(kd | hd);
                break :blk try g.print("{s}|{s}", .{ kl, hl });
            },
            // A keyed task: its key hole's set; the task under the key is a branch (`subText`).
            // In a component none: its handler writes the use's place (`readsUse`).
            .sub => |x| if (g.component) null else if (x.key) |kh| g.scopeLit(g.holeDeps(kh)) else g.scopeLit(x.on.deps),
            .raw => |b| try g.placeLit(b.labels),
            // A nested use in a component has `labels all`: no scope, its holes read the
            // outer use's scope (`readsUse`).
            .comp => |c| if (g.component) null else try g.placeLit(c.labels),
            .slot, .note => null,
            // An await (in a part tree, AW5; in the view lowering, AW6.1a): its key's read
            // set, so only a write of a field the key reads calls the key hole. A key that
            // reads nothing (the short form, a constant `key=`) is in `/@part`, a path no
            // write changes, so no write calls it (as its empty `b` set in the op list).
            .await_ => |x| blk: {
                const aw = g.awaits.items[x.id];
                const kd = g.holeDeps(aw.key);
                if (kd != 0) {
                    // An item task's default key (AW9.3): its read set is the paths its task
                    // reads (AW13), not the lists around it, so a write of another field of
                    // the item does not call the key.
                    if (aw.item and !aw.explicit_key and !g.part_tree) try g.ex_scopes.append(g.a, .{ .pos = aw.pos, .what = "{#await} key", .deps = kd, .verb = "reads", .note = "its scope: the paths its task reads, not the lists around it; a write of another field of the item does not call the key" });
                    break :blk g.partLit(kd);
                }
                if (!g.part_tree) try g.ex_scopes.append(g.a, .{ .pos = aw.pos, .what = "{#await} key", .deps = 0, .verb = "reads", .note = "its scope `/@part`: no write calls a key that reads nothing" });
                break :blk "/@part";
            },
            .text => null,
        };
    }

    /// A set that is all (a prop, a prop and state, `model`): in a component it is the use's
    /// scope, "" in the view.
    fn isAll(g: *const Gen, d: u64) bool {
        return d != 0 and (d == ALL_FIELDS or 64 - @clz(d) > g.paths.items.len);
    }

    /// In a component (AW14b, design F7), `n` or a node under it reads the use's scope: a
    /// hole, keys or key that reads all, a handler with no write labels (it writes the
    /// scope in effect), a nested use. A label scope is a subtree, and "" in it is that
    /// scope: so a node that holds such a node gets no narrowed scope (wider, never stale).
    /// Under it: its element children, the branches of a switch and the `{#key}` child, the
    /// item of an each, the pending part and the settled parts of an await (bounded under
    /// the write base, LC1b: their "" is the scope at the slot).
    fn readsUse(g: *Gen, n: VNode) bool {
        return switch (n) {
            .el => |el| {
                for (el.attrs) |at| switch (at) {
                    .hole => |x| if (g.isAll(g.holeDeps(x.idx))) return true,
                    .on => |h| if (h.deps != 0 and (h.deps == ALL_FIELDS or h.writers.len > 0 or g.isAll(h.deps))) return true,
                    else => {},
                };
                for (el.kids) |k| if (g.readsUse(k)) return true;
                return false;
            },
            .text => false,
            .text_of => |h| g.isAll(g.holeDeps(h)),
            .show => |x| g.isAll(g.holeDeps(x.hole)) or g.readsUse(x.kid.*),
            .key => |k| g.isAll(g.holeDeps(k.hole)) or g.readsUse(k.kid.*),
            .switch_ => |sw| {
                if (g.isAll(g.holeDeps(sw.hole))) return true;
                for (sw.branches) |br| if (g.readsUse(br)) return true;
                return false;
            },
            .each => |e| g.isAll(g.keys.items[e.keys].deps) or (if (e.by) |by| g.isAll(g.holeDeps(by.hole)) else false) or g.readsUse(e.kid.*),
            .await_ => |x| {
                const aw = g.awaits.items[x.id];
                if (g.isAll(g.holeDeps(aw.key)) or g.readsUse(x.pending.*)) return true;
                for ([_]?u32{ aw.then_, aw.catch_ }) |p| if (p) |pi| if (g.readsUse(g.parts.items[pi].tree)) return true;
                return false;
            },
            .sub => |x| x.on.deps != 0,
            // A slot holds the content of the use, which reads the use's scope (JF7).
            .comp, .raw, .slot => true,
            .note => false,
        };
    }

    /// The scope in effect at the root of a settled part of await `id` in a component: the
    /// await's scope (the part is bounded, LC1b), or "" (the use's scope) when it has none.
    /// When the await has none, no node around it has one either (`readsUse`).
    fn partRootScope(g: *Gen, id: u32) E![]const u8 {
        const aw = g.awaits.items[id];
        if (g.readsUse(.{ .await_ = .{ .id = id, .pending = aw.pending.? } })) return "";
        const kd = g.holeDeps(aw.key);
        return if (kd == 0) "/@part" else (try g.scopeLit(kd)) orelse "";
    }

    /// The direct text holes of element `el` have their own scopes: in a part tree (AW5), and
    /// where the view has labels when the holes of `el` (attributes and direct texts) do not
    /// all read one set (SC1). Then a write calls only the text holes that read it. When all
    /// read one set, the texts share the element's scope, so the output does not grow.
    fn ownTexts(g: *Gen, el: anytype) bool {
        if (g.part_tree) return true;
        if (!g.viewLabels()) return false;
        var first: ?u64 = null;
        for (el.attrs) |at| if (at == .hole) {
            const d = g.holeDeps(at.hole.idx);
            if (first == null) first = d else if (first.? != d) return true;
        };
        for (el.kids) |k| if (k == .text_of) {
            const d = g.holeDeps(k.text_of);
            if (first == null) first = d else if (first.? != d) return true;
        };
        return false;
    }

    /// The scope to write around `n`: its labels when they differ from the scope in effect.
    /// In a component only when nothing under `n` reads the use's scope (`readsUse`).
    fn scopeFor(g: *Gen, n: VNode) E!?[]const u8 {
        if (!g.viewLabels()) return null;
        if (g.component and g.readsUse(n)) return null;
        const lit = (try g.viewScope(n)) orelse return null;
        if (std.mem.eql(u8, lit, g.view_scope)) return null;
        g.used_scope = true;
        return lit;
    }

    // ---- lowering ----

    fn lowerAttrs(g: *Gen, el: *const parse.Element) E![]const AttrIR {
        const sc = g.opts.schema;
        var out: std.ArrayList(AttrIR) = .empty;
        const tag = el.tag.text(g.src);
        // The attribute names that `join` hole directives (`class:`) of this element give: each
        // is one hole, with the plain attribute of that name; `joined` records the done ones.
        var joins: std.ArrayList([]const u8) = .empty;
        var joined: std.ArrayList([]const u8) = .empty;
        for (el.attrs) |*at| if (g.attrKind(at.*) == .hole) {
            const d = sc.directive(at.prefix).?;
            if (d.join) try joins.append(g.a, try g.holeName(d, at));
        };
        // FM3: the element's bind into a form's draft, and its touch on blur (a field that is
        // not a choice), merged into the element's own handler of that event.
        var form_at: ?*const parse.Attr = null;
        const fb: ?FormBind = blk: {
            if (sc.form == null) break :blk null;
            for (el.attrs) |*at| {
                if (g.attrKind(at.*) != .bind) continue;
                try g.checkHandlerValue(at, el);
                if (try g.formBind(at, el)) |f| {
                    form_at = at;
                    break :blk f;
                }
            }
            break :blk null;
        };
        const blur: []const u8 = if (fb) |f| (if (f.choice) "" else sc.form.?.blur) else "";
        const touch: ?Body = if (blur.len > 0) try g.leafBody(form_at.?.value.expr.span.start, form_at.?.value.expr.span.end, &.{.{ .root = fb.?.root, .path = fb.?.path, .pos = form_at.?.value.expr.span.start }}, &.{try g.formCall(fb.?, "touch")}) else null;
        for (el.attrs) |*at| {
            const name = at.name.text(g.src);
            switch (g.attrKind(at.*)) {
                .on => {
                    if (at.arg.text(g.src).len == 0) return g.fail(at.name.start, "HANDLER", "`on={{|e| ...}}` is the handler of a subscription (`<boink:port>`, ...): on an element, name the event (`onclick`).", .{});
                    try g.checkHandlerValue(at, el);
                    if (fb) |f| try g.formDuplicate(f, at, blur);
                    // FM2: the handler of an event that a `bind:` of the element has is merged into it.
                    if (g.boundBy(el, at) != null) continue;
                    // FM3: the field's touch runs first in its own `onblur`.
                    const pre: Syn = if (touch != null and std.mem.eql(u8, at.arg.text(g.src), blur) and g.mergedOn(el, blur) == at) .{ .pre = touch } else .{};
                    const h = try g.handler(at, el, at.arg.text(g.src), null, null, pre);
                    try g.oneWriterList(out.items, h, at.name.start);
                    try out.append(g.a, .{ .on = h });
                },
                .bind => {
                    try g.checkHandlerValue(at, el);
                    const e = at.value.expr;
                    const what = try g.print("{s}:{s}", .{ at.prefix, at.arg.text(g.src) });
                    const u = try g.bindUse(at, el);
                    const b = u.b;
                    const c = g.exprCode(e);
                    // The hole reads the path and a hole `attr`; `{attr}` is mapped (`spliceBuf`).
                    // FM10: a typed select's hole also reads its options (`{options}`).
                    var codes: std.ArrayList(Code) = .empty;
                    try codes.append(g.a, c);
                    if (u.hole) try codes.append(g.a, u.attr.?);
                    // FM14: a group's `{options}` is the handler's only.
                    const hole_opts = if (std.mem.indexOf(u8, b.value, "{options}") != null) u.opts else null;
                    if (hole_opts) |o| try codes.append(g.a, o);
                    var more: std.ArrayList(Piece) = .empty;
                    if (u.attr != null) try more.append(g.a, .{ .key = "attr", .code = u.attr });
                    if (hole_opts != null) try more.append(g.a, .{ .key = "options", .code = hole_opts });
                    if (b.hole != 0) {
                        const h = try g.textHole(e.span.start, what, codes.items, try g.pattern(b.value, "", c, more.items));
                        try out.append(g.a, .{ .hole = .{ .kind = b.hole, .name = b.propName(), .idx = h } });
                    }
                    if (u.opts) |o| {
                        if (b.options.len > 0) g.opt_next = .{ .b = b, .opts = o, .path = c };
                    }
                    const bh = try g.handler(g.mergedOn(el, b.event) orelse at, el, b.event, null, if (g.mergedOn(el, b.event) != null) at else null, .{});
                    try g.oneWriterList(out.items, bh, at.name.start);
                    try out.append(g.a, .{ .on = bh });
                    if (form_at == at) try g.formAttrs(el, at, fb.?, blur, touch, &out);
                },
                .hole => {
                    const d = sc.directive(at.prefix).?;
                    const hname = try g.holeName(d, at);
                    if (d.join) {
                        if (!try g.firstJoin(&joined, hname)) continue;
                        try out.append(g.a, try g.joinHole(el, hname));
                        continue;
                    }
                    const e = try g.holeExpr(d, at);
                    const c = g.exprCode(e);
                    const h = try g.textHole(e.span.start, name, &.{c}, try g.pattern(d.value, at.arg.text(g.src), c, &.{}));
                    try out.append(g.a, .{ .hole = .{ .kind = d.hole, .name = hname, .idx = h } });
                },
                .static => {
                    const b = try g.staticCall(at);
                    var flat_what: std.ArrayList(u8) = .empty;
                    for (b.text.items) |ch| if (ch != '\n' and ch != '\t') try flat_what.append(g.a, ch) else if (ch == '\n') try flat_what.append(g.a, ' ');
                    const from = resolveArg(g.opts.schema.directive(at.prefix).?, at.arg.text(g.src), g.arg_names).from;
                    try g.ex_statics.append(g.a, .{ .pos = at.name.start, .what = try g.print("{s} = {s} ({s})", .{ g.src[at.name.start..at.name.end], flat_what.items, from }), .deps = 0 });
                    g.used_static = true;
                    try out.append(g.a, .{ .call = b });
                },
                .plain => {
                    if (has(joins.items, name)) {
                        if (!try g.firstJoin(&joined, name)) continue;
                        try out.append(g.a, try g.joinHole(el, name));
                        continue;
                    }
                    // FM10: an option of a typed select: its DOM value is its place.
                    if (g.opt_ctx) |o| if (std.mem.eql(u8, tag, o.b.options) and std.mem.eql(u8, name, "value")) {
                        try g.optionAttrs(o, at, &out);
                        continue;
                    };
                    switch (at.value) {
                        .none => try out.append(g.a, .{ .static = .{ .name = name, .lit = "\"\"" } }),
                        .text => |t| try out.append(g.a, .{ .static = .{ .name = name, .lit = try g.strLit(try decode(g.a, t.text(g.src))) } }),
                        .expr => |e| {
                            // A `bind:` entry reads it as `{attr}` (16.9): not a DOM attribute.
                            if (try g.bindReads(el, name)) continue;
                            try g.checkFunctionHole(e);
                            var kind: u8 = sc.holes.attr;
                            var w: []const u8 = "boink_str";
                            if (sc.isLive(tag, name)) {
                                kind = sc.holes.live;
                            } else if (sc.isFlag(name)) {
                                kind = sc.holes.flag;
                                w = "boink_flag";
                            } else if (sc.typedOf(tag, plainName(sc, at.*, g.src))) |t| {
                                // A+ (T7): the entry's encoder, `Style.size_wire(e)`, with `e` mapped.
                                if (t.module.len > 0) try g.addImport(try g.print("import {s}", .{t.module}));
                                const c = g.exprCode(e);
                                const h = try g.textHole(e.span.start, name, &.{c}, try g.pattern(t.value, "", c, &.{}));
                                try out.append(g.a, .{ .hole = .{ .kind = kind, .name = name, .idx = h } });
                                continue;
                            }
                            const h = try g.simpleHole(e.span.start, name, w, e);
                            try out.append(g.a, .{ .hole = .{ .kind = kind, .name = name, .idx = h } });
                        },
                        .mixed => |parts| {
                            var codes: std.ArrayList(Code) = .empty;
                            var r: Buf = .{};
                            try r.s(g.a, "Str.join_with([");
                            for (parts, 0..) |p, k| {
                                if (k > 0) try r.s(g.a, ", ");
                                switch (p) {
                                    .text => |t| try r.s(g.a, try g.strLit(try decode(g.a, t.text(g.src)))),
                                    .expr => |e| {
                                        try codes.append(g.a, g.exprCode(e));
                                        try r.buf(g.a, try g.wrapped("boink_str", g.exprCode(e)));
                                    },
                                }
                            }
                            try r.s(g.a, "], \"\")");
                            const loc = for (parts) |p| {
                                if (p == .expr) break p.expr.span.start;
                            } else at.name.start;
                            const h = try g.textHole(loc, name, codes.items, r);
                            try out.append(g.a, .{ .hole = .{ .kind = sc.holes.attr, .name = name, .idx = h } });
                        },
                    }
                },
            }
        }
        return out.toOwnedSlice(g.a);
    }

    /// FM10: the `value` attribute `at` of an option of the typed select `o`: the hole of its
    /// place (`option_value`), and with `option_prop` the flag hole of whether the bound list
    /// has it (`selected` of `select multiple`).
    fn optionAttrs(g: *Gen, o: OptCtx, at: *const parse.Attr, out: *std.ArrayList(AttrIR)) E!void {
        const sc = g.opts.schema;
        const v: Code = switch (at.value) {
            .text => |t| try g.literal(t),
            .expr => |e| g.exprCode(e),
            else => return g.fail(at.name.start, "BIND TYPE", "The `value` of an `<{s}>` of a typed `bind:` is static text or one hole, not text with holes.", .{o.b.options}),
        };
        const pos = if (at.value == .expr) at.value.expr.span.start else at.name.start;
        const h = try g.textHole(pos, "value", &.{ v, o.opts }, try g.spliceBuf(o.b.option_value, &.{ .{ .key = "options", .code = o.opts }, .{ .key = "option", .code = v } }));
        try out.append(g.a, .{ .hole = .{ .kind = sc.holes.attr, .name = "value", .idx = h } });
        if (o.b.option_prop.len == 0) return;
        const f = try g.textHole(pos, o.b.option_prop, &.{ o.path, v }, try g.spliceBuf(o.b.option_flag, &.{ .{ .key = "value", .code = o.path }, .{ .key = "option", .code = v } }));
        try out.append(g.a, .{ .hole = .{ .kind = if (sc.isLive(o.b.options, o.b.option_prop)) sc.holes.live else sc.holes.flag, .name = o.b.option_prop, .idx = f } });
    }

    /// The first handler `on<event>` of `el` (FM2): it runs in the act of a `bind:` of that event.
    fn mergedOn(g: *Gen, el: *const parse.Element, event: []const u8) ?*const parse.Attr {
        for (el.attrs) |*x| if (g.attrKind(x.*) == .on and std.mem.eql(u8, x.arg.text(g.src), event)) return x;
        return null;
    }

    /// The `bind:` of `el` whose act the handler `on` is merged into (FM2), or null.
    fn boundBy(g: *Gen, el: *const parse.Element, on: *const parse.Attr) ?*const parse.Attr {
        for (el.attrs) |*x| if (g.attrKind(x.*) == .bind) {
            const b = g.opts.schema.bindOf(el.tag.text(g.src), x.arg.text(g.src), g.statics(el) catch return null) orelse continue;
            if (g.mergedOn(el, b.event) == on) return x;
        };
        return null;
    }

    /// Handlers of one event share the writer list of the first (X2b.2 choice 2): with
    /// writers, a handler is the only one of its event on its element.
    fn oneWriterList(g: *Gen, before: []const AttrIR, h: HRef, pos: u32) E!void {
        const ev = h.event[0 .. std.mem.indexOfScalar(u8, h.event, ' ') orelse h.event.len];
        for (before) |x| if (x == .on) {
            const o = x.on;
            const oe = o.event[0 .. std.mem.indexOfScalar(u8, o.event, ' ') orelse o.event.len];
            if (std.mem.eql(u8, oe, ev) and (o.writers.len > 0 or h.writers.len > 0))
                return g.fail(pos, "PLACE", "Two handlers of `{s}` on one element, and one starts a task with `ctx.at`: the tasks of one event share one writer list. Write them as one handler.", .{ev});
        };
    }

    /// The attribute name of a `hole` directive: its `name` with the arg (`style:color` gives `color`).
    fn holeName(g: *Gen, d: *const schemam.Directive, at: *const parse.Attr) ![]const u8 {
        return std.mem.replaceOwned(u8, g.a, d.name, "{arg}", at.arg.text(g.src));
    }

    /// The expression of a `hole` directive; it needs one in braces.
    fn holeExpr(g: *Gen, d: *const schemam.Directive, at: *const parse.Attr) E!parse.Expr {
        return switch (at.value) {
            .expr => |e| e,
            else => g.fail(at.name.start, try upper(g.a, at.prefix), "`{s}:{s}` needs an expression in braces: `{s}`.", .{ at.prefix, at.arg.text(g.src), if (d.doc.len > 0) d.doc else try g.print("{s}:{s}={{e}}", .{ at.prefix, at.arg.text(g.src) }) }),
        };
    }

    /// True the first time `name` is joined on this element (then it is recorded).
    fn firstJoin(g: *Gen, joined: *std.ArrayList([]const u8), name: []const u8) !bool {
        if (has(joined.items, name)) return false;
        try joined.append(g.a, name);
        return true;
    }

    /// A schema pattern as Roc (`spliceBuf`): `{value}` is the copy of `c` (mapped), `{arg}` is
    /// `arg`, and `more` the other placeholders.
    fn pattern(g: *Gen, pat: []const u8, arg: []const u8, c: Code, more: []const Piece) !Buf {
        if (g.cur_part != null and more.len == 0 and std.mem.eql(u8, pat, "boink_str({value})")) return g.partStr(c);
        var parts: std.ArrayList(Piece) = .empty;
        try parts.appendSlice(g.a, &.{ .{ .key = "value", .code = c }, .{ .key = "arg", .text = arg } });
        try parts.appendSlice(g.a, more);
        return g.spliceBuf(pat, parts.items);
    }

    /// One hole for the attribute `name` of `el`: the parts of its `join` hole directives
    /// (`class:x={c}`) and of the plain attribute `name` (`class="a b"`), in source order,
    /// joined by spaces (`boink_join`, empty parts dropped).
    fn joinHole(g: *Gen, el: *const parse.Element, name: []const u8) E!AttrIR {
        const sc = g.opts.schema;
        var codes: std.ArrayList(Code) = .empty;
        var r: Buf = .{};
        var what: std.ArrayList(u8) = .empty;
        var loc: ?u32 = null;
        var kind: u8 = sc.holes.attr;
        g.used_join = true;
        try r.s(g.a, "boink_join([");
        var first = true;
        for (el.attrs) |*at| {
            const aname = at.name.text(g.src);
            const d: ?*const schemam.Directive = if (g.attrKind(at.*) == .hole) sc.directive(at.prefix).? else null;
            if (d) |x| {
                if (!x.join or !std.mem.eql(u8, try g.holeName(x, at), name)) continue;
            } else if (g.attrKind(at.*) != .plain or !std.mem.eql(u8, aname, name)) continue;
            if (!first) try r.s(g.a, ", ");
            first = false;
            var at_loc: u32 = at.name.start;
            if (d) |x| {
                const e = try g.holeExpr(x, at);
                at_loc = e.span.start;
                kind = x.hole;
                const c = g.exprCode(e);
                try codes.append(g.a, c);
                try r.buf(g.a, try g.pattern(x.value, at.arg.text(g.src), c, &.{}));
            } else switch (at.value) {
                .none => try r.s(g.a, "\"\""),
                .text => |t| {
                    at_loc = t.start;
                    try r.s(g.a, try g.strLit(try decode(g.a, t.text(g.src))));
                },
                .expr => |e| {
                    at_loc = e.span.start;
                    try codes.append(g.a, g.exprCode(e));
                    try r.buf(g.a, try g.wrapped("boink_str", g.exprCode(e)));
                },
                .mixed => return g.fail(at.name.start, try upper(g.a, name), "Use `{s}=\"a b\"` with the directives that join with it, not holes in the {s} text.", .{ name, name }),
            }
            if (loc == null) {
                loc = at_loc;
                try what.appendSlice(g.a, aname);
            } else try what.print(g.a, ", {s} {s}", .{ try g.locStr(at_loc), aname });
        }
        try r.s(g.a, "])");
        const h = try g.textHole(loc.?, what.items, codes.items, r);
        return .{ .hole = .{ .kind = kind, .name = name, .idx = h } };
    }

    fn strLit(g: *Gen, s: []const u8) ![]const u8 {
        var o: std.ArrayList(u8) = .empty;
        try o.append(g.a, '"');
        for (s) |c| switch (c) {
            '\\' => try o.appendSlice(g.a, "\\\\"),
            '"' => try o.appendSlice(g.a, "\\\""),
            '$' => try o.appendSlice(g.a, "\\$"),
            '\n' => try o.appendSlice(g.a, "\\n"),
            '\t' => try o.appendSlice(g.a, "\\t"),
            '\r' => try o.appendSlice(g.a, "\\r"),
            else => try o.append(g.a, c),
        };
        try o.append(g.a, '"');
        return o.items;
    }

    fn isWs(s: []const u8) bool {
        return std.mem.trim(u8, s, " \t\r\n").len == 0;
    }

    /// The text of a raw-content element, static and verbatim: no entities, all white space.
    fn rawKids(g: *Gen, nodes: []const parse.Node) E![]VNode {
        var out: std.ArrayList(VNode) = .empty;
        for (nodes) |n| try out.append(g.a, .{ .text = try g.strLit(n.text.text(g.src)) });
        return out.toOwnedSlice(g.a);
    }

    fn lower(g: *Gen, nodes: []const parse.Node, pre: bool) E![]VNode {
        var out: std.ArrayList(VNode) = .empty;
        const saved = g.scope.items.len;
        defer g.scope.shrinkRetainingCapacity(saved);
        // The element whose kids these nodes are; null for a block body (`kids_of` is set
        // only around the lowering of an element's kids).
        const parent = g.kids_of;
        g.kids_of = null;
        defer g.kids_of = parent;
        // The top of a use's content is a list: a slot render there is not a block's root (C3).
        const top = g.content_top;
        g.content_top = false;
        defer g.content_top = top;
        for (nodes) |*n| switch (n.*) {
            .element => |*el| {
                const tag = el.tag.text(g.src);
                if (isComponentTag(tag)) {
                    try out.append(g.a, try g.lowerComponent(el));
                    continue;
                }
                if (std.mem.startsWith(u8, tag, "boink:")) {
                    try out.append(g.a, try g.lowerSub(el));
                    continue;
                }
                // FM3: a form container: its form binds, buttons and resets (`formContainer`).
                const container = if (g.opts.schema.form) |w| w.container.len > 0 and std.mem.eql(u8, tag, w.container) else false;
                try g.formButton(el);
                if (container) try g.form_scopes.append(g.a, .{});
                g.opt_next = null;
                var attrs = try g.lowerAttrs(el);
                // FM10: the options of a typed select get their place as their DOM value.
                const opt_saved = g.opt_ctx;
                if (g.opt_next) |o| g.opt_ctx = o;
                g.opt_next = null;
                // Raw content (`<style>`): the parser gives one text node; it goes verbatim.
                try g.el_stack.append(g.a, el);
                g.kids_of = el;
                var kids = if (g.opts.schema.isRawContent(tag)) try g.rawKids(el.kids) else try g.lower(el.kids, pre or g.opts.schema.isRawText(tag));
                g.kids_of = null;
                _ = g.el_stack.pop();
                g.opt_ctx = opt_saved;
                if (container) {
                    const fs = g.form_scopes.pop().?;
                    if (fs.forms.items.len > 0) {
                        const r = try g.formContainer(el, attrs, kids, fs);
                        attrs = r.attrs;
                        kids = r.kids;
                    }
                }
                // The scroll handler of a windowed each in it, when this is its scroll box.
                if (g.pending_scroll.items.len > 0) attrs = try g.scrollAttrs(el, attrs);
                try out.append(g.a, .{ .el = .{ .tag = tag, .attrs = attrs, .kids = kids, .pos = el.open } });
            },
            .text => |t| {
                // As JSX: white space with a newline at the start or the end
                // of a text is layout and goes; other runs become one space.
                var raw = t.text(g.src);
                if (!pre) {
                    const lead = raw.len - std.mem.trimStart(u8, raw, " \t\r\n").len;
                    if (std.mem.indexOfScalar(u8, raw[0..lead], '\n') != null) raw = raw[lead..];
                    const trail = raw.len - std.mem.trimEnd(u8, raw, " \t\r\n").len;
                    if (std.mem.indexOfScalar(u8, raw[raw.len - trail ..], '\n') != null) raw = raw[0 .. raw.len - trail];
                    if (raw.len == 0) continue;
                }
                var s = try decode(g.a, raw);
                if (!pre) s = try collapse(g.a, s);
                try out.append(g.a, .{ .text = try g.strLit(s) });
            },
            .expr => |e| {
                try g.checkFunctionHole(e);
                const h = try g.simpleHole(e.span.start, "text", "boink_str", e);
                try out.append(g.a, .{ .text_of = h });
            },
            .if_ => |x| {
                if (x.arms.len == 1 and x.else_ == null) {
                    const h = try g.simpleHole(x.arms[0].cond.span.start, "{#if}", "boink_flag", x.arms[0].cond);
                    for (try g.lower(x.arms[0].body, pre)) |kid| {
                        const p = try g.a.create(VNode);
                        p.* = kid;
                        try out.append(g.a, .{ .show = .{ .hole = h, .kid = p } });
                    }
                } else {
                    // Switch on "0", "1", ...: one key hole.
                    var codes: std.ArrayList(Code) = .empty;
                    var r: Buf = .{};
                    for (x.arms, 0..) |arm, i| {
                        const c = g.exprCode(arm.cond);
                        try codes.append(g.a, c);
                        if (i > 0) try r.s(g.a, " else ");
                        try r.s(g.a, "if (");
                        try r.buf(g.a, try g.codeBuf(c));
                        try r.f(g.a, ") \"{d}\"", .{i});
                    }
                    try r.f(g.a, " else \"{d}\"", .{x.arms.len});
                    const h = try g.textHole(x.arms[0].cond.span.start, "{#if}", codes.items, r);
                    var branches: std.ArrayList(VNode) = .empty;
                    for (x.arms) |arm| try branches.append(g.a, try g.single(try g.lower(arm.body, pre), x.open, "an `{#if}` branch with `{:else}`"));
                    if (x.else_) |el| try branches.append(g.a, try g.single(try g.lower(el, pre), x.open, "an `{:else}` branch")) else try branches.append(g.a, .{ .text = "\"\"" });
                    try out.append(g.a, .{ .switch_ = .{ .hole = h, .branches = try branches.toOwnedSlice(g.a) } });
                }
            },
            .each => |*ea| try g.lowerEach(&out, ea, pre, parent, nodes),
            .key => |kb| {
                const h = try g.simpleHole(kb.e.span.start, "{#key}", "boink_str", kb.e);
                if (kb.as_) |as_| try g.scope.append(g.a, .{ .name = as_.text(g.src), .kind = .{ .const_ = .{ .code = g.exprCode(kb.e), .scope_len = g.scope.items.len, .each_from = null } } });
                const kid = try g.a.create(VNode);
                kid.* = try g.single(try g.lower(kb.body, pre), kb.open, "a `{#key}` block");
                if (kb.as_ != null) g.scope.shrinkRetainingCapacity(g.scope.items.len - 1);
                try out.append(g.a, .{ .key = .{ .hole = h, .kid = kid } });
            },
            .const_ => |c| {
                try g.scope.append(g.a, .{ .name = c.name.text(g.src), .kind = .{ .const_ = .{ .code = g.exprCode(c.e), .scope_len = g.scope.items.len, .each_from = g.each_stack.items.len } } });
            },
            .snippet => {},
            .await_ => |*aw| try out.append(g.a, try g.lowerAwait(aw, pre)),
            .match_ => |*m| {
                // Switch on "0", "1", ...: the key hole is Roc's `match` (`matchKey`).
                const mid = try g.pushMatch(m);
                const key = try g.matchKey(m);
                const h = try g.textHole(m.open, "{#match}", &.{key}, try g.codeBuf(key));
                var branches: std.ArrayList(VNode) = .empty;
                for (m.cases, 0..) |*cs, ci| {
                    const before = g.scope.items.len;
                    try g.pushPayloads(mid, @intCast(ci), cs, m.e, false);
                    try g.case_stack.append(g.a, .{ .match = mid, .case = @intCast(ci), .scope_len = before });
                    try branches.append(g.a, try g.single(try g.lower(cs.body, pre), cs.at, "a `{:case}`"));
                    _ = g.case_stack.pop();
                    g.scope.shrinkRetainingCapacity(before);
                }
                try out.append(g.a, .{ .switch_ = .{ .hole = h, .branches = try branches.toOwnedSlice(g.a) } });
            },
            .render => |r| switch (try g.renderKind(r)) {
                .snippet => |sn| {
                    const len0 = try g.pushSnippet(sn.snip, sn.args, r.e.span.start);
                    try out.appendSlice(g.a, try g.lower(sn.snip.body, pre));
                    g.popSnippet(len0);
                },
                .raw => |rw| {
                    if (g.content_depth > 0) return g.fail(r.e.span.start, "RENDER", "A plain Roc view in the content of a component use is not built yet: render it next to the use.", .{});
                    var b: Buf = .{};
                    if (rw.at) |p| {
                        try g.addImport("import core.Lift");
                        try g.addImport("import core.Lens");
                        var path: std.ArrayList(u8) = .empty;
                        try path.appendSlice(g.a, p.root.field);
                        for (p.path) |seg| try path.print(g.a, ".{s}", .{seg});
                        try b.f(g.a, "Lift.focus(Lens.new(|boink_m| boink_m.{s}, |boink_m, boink_g| ", .{path.items});
                        var full: std.ArrayList([]const u8) = .empty;
                        try full.append(g.a, p.root.field);
                        try full.appendSlice(g.a, p.path);
                        try b.buf(g.a, try g.pathUpdate("boink_m", full.items, try Buf.of(g.a, try g.print("boink_g(boink_m.{s})", .{path.items}))));
                        try b.s(g.a, "), ");
                        try b.buf(g.a, try g.codeBuf(rw.code));
                        try b.s(g.a, ")");
                    } else try b.buf(g.a, try g.codeBuf(rw.code));
                    // At a place, the view reads and writes only under it (`Lift.focus`).
                    const rdeps: u64 = if (rw.at) |p| (try g.placeBits(p)) | (try g.enclosingBits(&.{})) else ALL_FIELDS;
                    const labels = try g.labelsOf(rdeps);
                    if (rw.code.mapped) try g.ex_scopes.append(g.a, .{ .pos = rw.code.start, .what = "{@render}", .deps = rdeps });
                    try out.append(g.a, .{ .raw = .{ .buf = b, .labels = labels } });
                },
                .slot => |sl| {
                    if (g.cur_part != null) return g.fail(r.open, "SLOT", "The slot `{s}` is in a part of an `{{#await}}`: a slot there is not built yet.", .{g.own_slots[sl.idx].name});
                    const root = parent == null and !top;
                    var fb: ?[]VNode = null;
                    if (sl.fallback) |f| {
                        const kids = try g.lower(f, pre);
                        fb = if (root) try g.a.dupe(VNode, &.{try g.single(kids, r.open, "the fallback of a slot that is the root of a block")}) else kids;
                    }
                    const site: ?u32 = if (g.own_slots[sl.idx].dynamic) try g.slotSite(sl.idx, sl.args, r.open) else null;
                    try out.append(g.a, .{ .slot = .{ .idx = sl.idx, .root = root, .fallback = fb, .site = site } });
                },
            },
        };
        return out.toOwnedSlice(g.a);
    }

    fn lowerEach(g: *Gen, out: *std.ArrayList(VNode), ea: *const parse.Each, pre: bool, parent: ?*const parse.Element, siblings: []const parse.Node) E!void {
        const id = try g.pushEach(ea);
        const info = &g.eaches.items[id];
        var by: @FieldType(@FieldType(VNode, "each"), "by") = null;
        if (info.sel) |sel| {
            // `each_sel`: the selected key hole; the items may not read outer fields or places.
            if (info.watch_all) |pos|
                return g.fail(pos, "SELECT", "An item of an `{{#each ... select=}}` reads a prop or the model here: the host refreshes only the old and the new selected item. Without `select=`, the items refresh when it changes.", .{});
            if (info.watch.items.len > 0) {
                const w = (try g.placePath(info.watch.items[0])) orelse "the model";
                return g.fail(info.watch_pos.items[0], "SELECT", "An item of an `{{#each ... select=}}` reads or writes `{s}`, a place outside its item: the host refreshes only the old and the new selected item. Without `select=`, the items refresh when `{s}` changes.", .{ w, w });
            }
            if (info.outer.items.len > 0)
                return g.fail(info.outer_pos.items[0], "SELECT", "An item of an `{{#each ... select=}}` reads `{s}`, a field outside the item: the host refreshes only the old and the new selected item. Without `select=`, the items refresh when `{s}` changes.", .{ info.outer.items[0], info.outer.items[0] });
            g.table = .texts;
            const r = try Buf.of(g.a, try g.readPlace(sel, "boink_m"));
            const what = try g.print("{{#each}} select: {s}", .{try collapse(g.a, ea.select.?.span.text(g.src))});
            g.next_deps = if (g.component) ALL_FIELDS else (try g.placeBits(sel)) | (try g.enclosingBits(&.{}));
            by = .{ .kind = 0, .hole = try g.addArm(&g.texts, true, ea.open, what, &.{}, r) };
        } else if (info.outer.items.len > 0 or info.watch.items.len > 0 or info.watch_all != null) {
            // An `each_with` of the outer fields and the watched places (EL1): the host does not
            // call its hole; a write of them refreshes all items (C2). The lists around it only
            // with outer fields: a watched place has its path.
            g.table = .texts;
            const r = try Buf.of(g.a, "\"\"");
            const o = info.outer.items;
            var names: std.ArrayList([]const u8) = .empty;
            try names.appendSlice(g.a, o);
            for (info.watch.items) |w| try names.append(g.a, (try g.placePath(w)) orelse "all");
            if (info.watch_all != null) try names.append(g.a, "all");
            const kind = if (info.watch.items.len == 0 and info.watch_all == null) "fields" else "reads";
            const what = try g.print("{{#each}} outer {s}: {s}", .{ kind, try std.mem.join(g.a, ", ", names.items) });
            var od: u64 = if (o.len > 0) try g.enclosingBits(&.{}) else 0;
            for (o) |fname| od |= try g.fieldBit(fname);
            for (info.watch.items) |w| od |= try g.placeBits(w);
            if (info.watch_all != null) od = ALL_FIELDS;
            g.next_deps = if (g.component) ALL_FIELDS else od;
            by = .{ .kind = 1, .hole = try g.addArm(&g.texts, false, ea.open, what, &.{}, r) };
        }
        if (info.win != null) return g.lowerWindow(out, ea, id, by, pre, parent, siblings);
        // A windowed each in mode `host` (DVUI): the place checks, then a plain keyed each;
        // the host culls its rows. Nothing writes the window field (docs/TEMPLATES_DESIGN.md 5.13).
        if (ea.window) |we| {
            const box = try g.windowBox(ea, parent, siblings);
            // The window type (`Lift.Window`) resolves as in mode `lift`: the template is the same on every target.
            try g.addImport("import core.Lift");
            try g.ex_leaves.append(g.a, .{ .pos = we.span.start, .kind = "window", .what = try g.print("{s}: mode host, the {s} host culls the rows in <{s}>; nothing writes {s}", .{ we.span.text(g.src), g.opts.schema.name, box.tag.text(g.src), we.span.text(g.src) }), .deps = 0 });
        }
        // Keys hole.
        g.table = .keys;
        const list = if (info.iter != null) "" else try g.listExpr(id, "boink_m");
        const kc = g.exprCode(ea.key.?);
        try g.scope.append(g.a, .{ .name = info.item_name, .kind = .{ .item = id } });
        // The names of a pattern are the parameters of the keys lambda, not names to bind.
        g.pat_skip = info.pat_names;
        const kb = if (info.keep) |pc| try g.bindings(&.{ kc, pc }, info.item_name) else if (info.iter) |ic| try g.bindings(&.{ kc, ic }, info.item_name) else try g.bindings(&.{kc}, info.item_name);
        g.pat_skip = &.{};
        g.scope.shrinkRetainingCapacity(g.scope.items.len - 1);
        var klines = try g.prelude(kb, "boink_m");
        var kr: Buf = .{};
        if (info.iter) |ic| {
            // IT1: the keys of the items that the source makes, in the order of `iter`.
            try kr.s(g.a, "List.from_iter((");
            try kr.code(g.a, ic, ic.start, ic.end);
            try kr.s(g.a, ").iter()).map(|");
            try g.keyParam(&kr, info.*, kc);
            try kr.s(g.a, "| ");
            try kr.buf(g.a, try g.wrapped("boink_str", kc));
            try kr.s(g.a, ")");
        } else if (info.keep) |pc| {
            // Indexed keys "\u(01)<index> <key>" of the kept items: the host puts the source index in the env (5.12).
            klines = try g.withKeep(klines, pc);
            try kr.f(g.a, "{s}.fold_with_index([], |boink_acc, {s}, boink_at| if (boink_keep({s})) boink_acc.append(Str.concat(\"\\u(01)${{boink_at.to_str()}} \", ", .{ list, info.item_name, info.item_name });
            try kr.buf(g.a, try g.wrapped("boink_str", kc));
            try kr.s(g.a, ")) else boink_acc)");
        } else {
            // A stored list: the host may ask for a range (a drop self, docs/BOINK_WRITES.md 3.3).
            g.used_range = true;
            g.markEnv();
            const at = if (info.cn_top) |t| blk: {
                g.markCn();
                break :blk try g.print("boink_d + boink_cn.k + {d}", .{info.depth - t});
            } else if (g.component) blk: {
                g.markScope();
                break :blk try g.print("boink_d + boink_step + {d}", .{info.depth});
            } else if (info.depth == 0) "boink_d" else try g.print("boink_d + {d}", .{info.depth});
            try kr.f(g.a, "boink_range({s}, boink_env, {s}).map(|", .{ list, at });
            try g.keyParam(&kr, info.*, kc);
            try kr.s(g.a, "| ");
            try kr.buf(g.a, try g.wrapped("boink_str", kc));
            try kr.s(g.a, ")");
        }
        const tag_text = try g.tagText(ea);
        g.next_deps = if (g.component) ALL_FIELDS else (try g.boundBits(kb)) | (try g.placeBits(info.src)) | (try g.enclosingBits(kb));
        if (!g.component) g.next_why = boundWhy(kb);
        const keys = try g.addArm(&g.keys, false, ea.open, tag_text, klines, kr);
        // The stored mark (W5): a root field (or a payload, JF5) shown index for index, whose
        // keys read only it, so an edit report of another list cannot match this each.
        const stored = g.markedEach(info.*) and !info.key_list and g.keys.items[keys].deps == try g.placeBits(info.src);
        // Item.
        const before = try g.pushItemScope(id);
        const body = try g.lower(ea.body, pre);
        g.popItemScope(before);
        const kid = try g.a.create(VNode);
        kid.* = try g.single(body, ea.open, "an `{#each}` item");
        const ix = try g.indexMark(id);
        try g.indexNote(keys, id);
        const src = g.eaches.items[id].src;
        const stored_list = if (stored and src.root == .field) src.root.field else "";
        try out.append(g.a, .{ .each = .{ .keys = keys, .by = by, .kid = kid, .stored = stored, .ix = ix, .list = stored_list } });
        try g.lowerElse(out, ea, id, pre);
    }

    /// IT1: `List.from_iter((SRC).iter())` of iterated each `id` and `tail`, with the names that
    /// the source reads bound before it, as an expression of `boink_m`.
    fn iterExpr(g: *Gen, id: u32, tail: []const u8) !Buf {
        const info = g.eaches.items[id];
        const ic = info.iter.?;
        var blk: Block = .{};
        try blk.lines.appendSlice(g.a, try g.prelude(info.iter_b, "boink_m"));
        try blk.result.s(g.a, "List.from_iter((");
        try blk.result.code(g.a, ic, ic.start, ic.end);
        try blk.result.f(g.a, ").iter()){s}", .{tail});
        return g.asExpr(blk);
    }

    /// The items among the bindings `bs` have their accessors read (IT1).
    fn markBoundItems(g: *Gen, bs: []const Bound) void {
        for (bs) |b| {
            if (b.own) |own| g.markBoundItems(own);
            if (b.kind == .item) g.eaches.items[b.kind.item].used_item = true;
        }
    }

    /// The parameter of the keys lambda: the item name, or the pattern of the each (IT1), with
    /// each name the key does not read turned into `_`.
    fn keyParam(g: *Gen, b: *Buf, info: EachInfo, kc: Code) !void {
        const pe = info.pat orelse return b.s(g.a, info.item_name);
        try g.patternWith(b, pe, try g.uses(kc));
    }

    /// `boink explain` (IX1): the keys row of an each whose items read its index says so.
    /// IT1: that of an iterated each says it is read-only.
    fn indexNote(g: *Gen, keys: u32, id: u32) E!void {
        if (g.opts.explain == .none) return;
        if (g.eaches.items[id].iter != null) g.keys.items[keys].note = "iterated: the items are read-only";
        if (!g.eaches.items[id].ix_self) return;
        const bits = try g.indexBits(id);
        if (bits == 0) return;
        const l = try g.labelsOf(bits);
        const ix = try g.print("its items read its index, {s}: the index mark refreshes them when the items shift", .{if (l.len > 0) l else "all"});
        const old = g.keys.items[keys].note;
        g.keys.items[keys].note = if (old.len > 0) try g.print("{s}; {s}", .{ old, ix }) else ix;
    }

    /// The `{:else}` of an each: a `Show` of each of its nodes, on "no item".
    fn lowerElse(g: *Gen, out: *std.ArrayList(VNode), ea: *const parse.Each, id: u32, pre: bool) E!void {
        const info = &g.eaches.items[id];
        if (ea.else_) |el| {
            g.table = .texts;
            var r: Buf = .{};
            g.used_flag = true;
            var elines: []const Buf = &.{};
            var edeps: u64 = (try g.placeBits(info.src)) | (try g.enclosingBits(&.{}));
            if (info.keep) |pc| {
                // No kept item.
                const pb = try g.bindings(&.{pc}, null);
                edeps |= try g.boundBits(pb);
                elines = try g.withKeep(try g.prelude(pb, "boink_m"), pc);
                try r.f(g.a, "boink_flag(!({s}.any(boink_keep)))", .{try g.listExpr(id, "boink_m")});
            } else if (info.iter) |ic| {
                // IT1: no item that the source makes.
                elines = try g.prelude(info.iter_b, "boink_m");
                try r.s(g.a, "boink_flag(List.from_iter((");
                try r.code(g.a, ic, ic.start, ic.end);
                try r.s(g.a, ").iter()).is_empty())");
            } else {
                // A part value's type is known only where the part is used: `List.is_empty` (AW6.4).
                if (g.eachPart(id) != null) try r.f(g.a, "boink_flag(List.is_empty({s}))", .{try g.listExpr(id, "boink_m")}) else try r.f(g.a, "boink_flag({s}.is_empty())", .{try g.listExpr(id, "boink_m")});
            }
            g.next_deps = if (g.component) ALL_FIELDS else edeps;
            const h = try g.addArm(&g.texts, true, ea.open, "{#each} {:else}", elines, r);
            for (try g.lower(el, pre)) |e2| {
                const p = try g.a.create(VNode);
                p.* = e2;
                try out.append(g.a, .{ .show = .{ .hole = h, .kid = p } });
            }
        }
    }

    // ---- the windowed list (docs/TEMPLATES_DESIGN.md 5.13, docs/BOINK_SCHEMA.md 22) ----

    /// The checks of `window={path}` that need no parent (pass 1): the target has a window
    /// entry that boink lowers, the each is at the root of an app template with no
    /// `select=` (version 1), and the path is a root field path of a
    /// type in the entry's `types` when the script declares it. The window place.
    fn windowPlace(g: *Gen, ea: *const parse.Each, info: EachInfo, we: parse.Expr) E!Place {
        const sc = g.opts.schema;
        const pos = we.span.start;
        const w = sc.window orelse return g.fail(pos, "WINDOW TARGET", "The {s} schema has no windowed list: `window=` needs a frontend schema with a `window` entry (docs/BOINK_SCHEMA.md 22).", .{sc.name});
        if (g.component or info.depth > 0) return g.fail(pos, "WINDOW", "A windowed each is at the root of an app template (version 1): not in a component and not in another `{{#each}}`.", .{});
        if (ea.select) |se| return g.fail(se.span.start, "WINDOW", "`select=` and `window=` together: read the selection as an outer field (`{{#if c.id == sel}}`); only the mounted rows refresh.", .{});
        const bad = "`window={{{s}}}` takes a model field (or a field path) that holds the window, of type `{s}`.";
        const pp = try g.asPath(g.src, we.toks) orelse return g.fail(pos, "WINDOW", bad, .{ we.span.text(g.src), w.types[0] });
        const p = try g.place(pp.root, pp.path) orelse return g.fail(pos, "WINDOW", bad, .{ we.span.text(g.src), w.types[0] });
        if (p.root != .field) return g.fail(pos, "WINDOW", bad, .{ we.span.text(g.src), w.types[0] });
        var ty: ?[]const u8 = g.fieldType(p.root.field);
        for (p.path) |seg| ty = if (ty) |t| try g.fieldOfType(t, seg) else null;
        if (ty) |t0| {
            const t = std.mem.trim(u8, t0, " \t\r\n");
            // A type alias of the script names its body (`W : Lift.Window`).
            var body = t;
            for (g.aliases) |al| if (std.mem.eql(u8, al.name, t)) {
                body = std.mem.trim(u8, al.body, " \t\r\n");
            };
            if (!has(w.types, t) and !has(w.types, body)) {
                var names: std.ArrayList([]const u8) = .empty;
                for (w.types) |x| try names.append(g.a, try g.print("`{s}`", .{x}));
                return g.fail(pos, "WINDOW TYPE", "`{s}` is a `{s}`; a windowed each needs a {s} (the `types` of the {s} schema's `window`).", .{ we.span.text(g.src), t, try joinOr(g.a, names.items), sc.name });
            }
        }
        return p;
    }

    /// The checks of the place of a windowed each (pass 2): it is the only child of an
    /// element (white space and `{@const}` aside), in the entry's `parents`, and an element
    /// not in `through` is around it. The scroll box.
    fn windowBox(g: *Gen, ea: *const parse.Each, parent: ?*const parse.Element, siblings: []const parse.Node) E!*const parse.Element {
        const sc = g.opts.schema;
        const w = sc.window.?;
        const only = "A windowed each is the only child of its parent element (white space and `{{@const}}` aside): the spacers size from the top of the scroll box.";
        const el = parent orelse return g.fail(ea.open, "WINDOW PLACE", only, .{});
        for (siblings) |*n| switch (n.*) {
            .each => |*x| if (x != ea) return g.fail(x.open, "WINDOW PLACE", only, .{}),
            .text => |t| if (!isWs(t.text(g.src))) return g.fail(t.start, "WINDOW PLACE", only, .{}),
            .const_ => {},
            else => return g.fail(nodeStart(n.*), "WINDOW PLACE", only, .{}),
        };
        const tag = el.tag.text(g.src);
        if (w.parents.len > 0 and !has(w.parents, tag)) {
            var names: std.ArrayList([]const u8) = .empty;
            for (w.parents) |x| try names.append(g.a, try g.print("`<{s}>`", .{x}));
            return g.fail(ea.open, "WINDOW PLACE", "On {s} a windowed each is the only child of a {s}, not of `<{s}>`.", .{ sc.name, try joinOr(g.a, names.items), tag });
        }
        // The scroll box: the parent, or the first element around it not in `through`.
        var k = g.el_stack.items.len;
        while (k > 0) {
            k -= 1;
            const box = g.el_stack.items[k];
            if (!has(w.through, box.tag.text(g.src))) return box;
        }
        return g.fail(ea.open, "WINDOW PLACE", "A windowed each in `<{s}>` needs a scroll box around it: `<{s}>` gives the scroll handler to the element around it.", .{ tag, tag });
    }

    /// The attributes of `el` with the scroll handlers of the windowed eaches whose box it is.
    fn scrollAttrs(g: *Gen, el: *const parse.Element, attrs: []const AttrIR) E![]const AttrIR {
        var out: std.ArrayList(AttrIR) = .empty;
        var rest: std.ArrayList(PendingScroll) = .empty;
        try out.appendSlice(g.a, attrs);
        for (g.pending_scroll.items) |p| {
            if (p.box == el) try out.append(g.a, .{ .on = p.on }) else try rest.append(g.a, p);
        }
        if (out.items.len == attrs.len) return attrs;
        g.pending_scroll = rest;
        return out.toOwnedSlice(g.a);
    }

    /// `Str.concat(e.to_str(), "px")`: a size of the window with the schema's suffix.
    fn sizeText(g: *Gen, e: []const u8) ![]const u8 {
        const suffix = g.opts.schema.window.?.suffix;
        if (suffix.len == 0) return g.print("{s}.to_str()", .{e});
        return g.print("Str.concat({s}.to_str(), {s})", .{ e, try g.strLit(suffix) });
    }

    /// A spacer element of the schema's entry, its size from text hole `idx`.
    fn spacerNode(g: *Gen, sp: *const schemam.Spacer, idx: u32) E!VNode {
        var attrs: std.ArrayList(AttrIR) = .empty;
        for (sp.statics) |x| try attrs.append(g.a, .{ .static = .{ .name = x.name, .lit = try g.strLit(x.value) } });
        try attrs.append(g.a, .{ .hole = .{ .kind = sp.hole, .name = sp.name, .idx = idx } });
        return .{ .el = .{ .tag = sp.tag, .attrs = try attrs.toOwnedSlice(g.a), .kids = &.{} } };
    }

    /// A window handler (scroll, pin, unpin): mode 4, it writes the window path only; a
    /// window move (mode bit 16), so its refresh plays no animation.
    fn windowHandler(g: *Gen, event: []const u8, pos: u32, what: []const u8, lines: []const Buf, rhs: []const u8, wbits: u64) E!HRef {
        const p = g.eaches.items[g.innermostEach().?].win.?;
        var full: std.ArrayList([]const u8) = .empty;
        try full.append(g.a, p.root.field);
        try full.appendSlice(g.a, p.path);
        const result = try g.pathUpdate("boink_m", full.items, try Buf.of(g.a, rhs));
        g.next_deps = wbits;
        const idx = try g.addArm(&g.acts, false, pos, what, lines, result);
        try g.ex_handlers.append(g.a, .{ .pos = pos, .what = what, .deps = wbits });
        return .{ .event = event, .mode = 4, .idx = idx, .with = false, .deps = wbits, .window = true };
    }

    /// A windowed each in `lift` mode (docs/TEMPLATES_DESIGN.md 5.13): the parts of
    /// `Lift.each_window` from the schema's `window` entry, on the helpers of `Lift` (one
    /// plan for the L3 form and this one). In order: the top spacer, the fillers (`fill`),
    /// the rows (an each of a switch: "0" the item, "1" a gap spacer), the bottom spacer,
    /// then the `{:else}`. The scroll handler goes on the scroll box; the item's root
    /// element gets the pin handlers (`pin`). Every handler has mode 4 and writes only the
    /// window path, so a scroll calls no hole of a row that stays; and mode bit 16 (a
    /// window move), so the rows a scroll mounts or unmounts play no animation.
    fn lowerWindow(g: *Gen, out: *std.ArrayList(VNode), ea: *const parse.Each, id: u32, by: @FieldType(@FieldType(VNode, "each"), "by"), pre: bool, parent: ?*const parse.Element, siblings: []const parse.Node) E!void {
        const w = g.opts.schema.window.?;
        const box = try g.windowBox(ea, parent, siblings);
        const sp = w.spacerOf(parent.?.tag.text(g.src)).?;
        try g.addImport("import core.Lift");
        const info = g.eaches.items[id];
        const win = info.win.?;
        const we = ea.window.?;
        const list = try g.listExpr(id, "boink_m");
        const wexpr = try g.readPlace(win, "boink_m");
        const wbits = try g.placeBits(win);
        // The key as a function of the item, and the names it reads besides the item.
        const kc = g.exprCode(ea.key.?);
        try g.scope.append(g.a, .{ .name = info.item_name, .kind = .{ .item = id } });
        // With `keep_if` the plan holes also read the filter (`boink_keep`) and its names.
        const kb = if (info.keep) |pc| try g.bindings(&.{ kc, pc }, info.item_name) else try g.bindings(&.{kc}, info.item_name);
        g.scope.shrinkRetainingCapacity(g.scope.items.len - 1);
        const ldeps = (try g.boundBits(kb)) | (try g.placeBits(info.src)) | wbits;
        var keyfn: Buf = .{};
        try keyfn.f(g.a, "|{s}| ", .{info.item_name});
        try keyfn.buf(g.a, try g.wrapped("boink_str", kc));
        // `Lift.<helper>(LIST, WIN, KEY)` with the key's prelude: a hole of the plan. With
        // `keep_if`: `Lift.window_kept_<part>(LIST, boink_keep, WIN, KEY)`, the plan over the
        // kept items; a row's env entry is its index in the source list (5.12).
        const Plan = struct {
            fn hole(gg: *Gen, table: *std.ArrayList(Arm), tbl: Table, helper: []const u8, what: []const u8, e: *const parse.Each, kbs: []const Bound, keep: ?Code, l: []const u8, wx: []const u8, kf: Buf, deps: u64, size: bool) E!u32 {
                gg.table = tbl;
                var lines = try gg.prelude(kbs, "boink_m");
                var c: Buf = .{};
                if (keep) |pc| {
                    lines = try gg.withKeep(lines, pc);
                    try c.f(gg.a, "Lift.window_kept_{s}({s}, boink_keep, {s}, ", .{ helper["window_".len..], l, wx });
                } else try c.f(gg.a, "Lift.{s}({s}, {s}, ", .{ helper, l, wx });
                try c.buf(gg.a, kf);
                try c.s(gg.a, ")");
                var r: Buf = .{};
                if (size) {
                    const suffix = gg.opts.schema.window.?.suffix;
                    if (suffix.len > 0) try r.s(gg.a, "Str.concat(");
                    try r.buf(gg.a, c);
                    try r.s(gg.a, ".to_str()");
                    if (suffix.len > 0) try r.f(gg.a, ", {s})", .{try gg.strLit(suffix)});
                } else r = c;
                gg.next_deps = deps;
                return gg.addArm(table, false, e.open, what, lines, r);
            }
        };
        const top = try Plan.hole(g, &g.texts, .texts, "window_top", "window top", ea, kb, info.keep, list, wexpr, keyfn, ldeps, true);
        try out.append(g.a, try g.spacerNode(sp, top));
        if (w.fill) {
            // Zero-size spacers after the top spacer keep the row stripe (`Lift.Window.stripe`).
            const fkeys = try Plan.hole(g, &g.keys, .keys, "window_fill_keys", "window fill", ea, kb, info.keep, list, wexpr, keyfn, ldeps, false);
            g.table = .texts;
            g.next_deps = 0;
            const zero = try g.addArm(&g.texts, true, ea.open, "window filler", &.{}, try Buf.of(g.a, try g.strLit(try g.print("0{s}", .{w.suffix}))));
            const fk = try g.a.create(VNode);
            fk.* = try g.spacerNode(sp, zero);
            try out.append(g.a, .{ .each = .{ .keys = fkeys, .by = null, .kid = fk } });
        }
        // The rows: indexed keys (a row's env entry is its index in the list, a gap's is
        // above every index, `Lift.window_keys`), so the place and gap holes read the env.
        const keys = try Plan.hole(g, &g.keys, .keys, "window_keys", "window keys", ea, kb, info.keep, list, wexpr, keyfn, ldeps, false);
        g.table = .texts;
        g.markEnv();
        g.next_deps = 0;
        const at_place = try g.addArm(&g.texts, false, ea.open, "window place", &.{}, try Buf.of(g.a, "if (Lift.window_is_gap(boink_env, boink_d)) \"1\" else \"0\""));
        g.table = .texts;
        g.markEnv();
        g.next_deps = wbits;
        const gap = try g.addArm(&g.texts, false, ea.open, "window gap", &.{}, try Buf.of(g.a, try g.sizeText(try g.print("Lift.window_gap(boink_env, boink_d, {s})", .{wexpr}))));
        // The item, with the pin handlers on its root element. The window handlers sit at
        // `window={...}`, where the item and its index are in scope.
        if (w.pin != null and itemRoot(g.src, ea.body) == null)
            return g.fail(ea.open, "WINDOW ITEM ROOT", "The item of a windowed each is one element: it gets the focus handlers (`{s}`, `{s}`) that keep a focused row mounted.", .{ w.pin.?.in, w.pin.?.out });
        const before = try g.pushItemScope(id);
        const body = try g.lower(ea.body, pre);
        var item = try g.single(body, ea.open, "an `{#each}` item");
        g.table = .acts;
        g.uses_ev[@backingInt(Table.acts)] = true;
        const scroll = try g.windowHandler(w.scroll, we.span.start, try g.print("{s}, window", .{w.scroll}), &.{}, try g.print("Lift.window_scrolled({s}, boink_ev)", .{wexpr}), wbits);
        try g.pending_scroll.append(g.a, .{ .box = box, .on = scroll });
        if (w.pin) |pin| {
            if (item != .el) return g.fail(ea.open, "WINDOW ITEM ROOT", "The item of a windowed each is one element: it gets the focus handlers (`{s}`, `{s}`) that keep a focused row mounted. A component is not one.", .{ pin.in, pin.out });
            g.table = .acts;
            const pb = try g.bindings(&.{kc}, null);
            const plines = try g.prelude(pb, "boink_m");
            var key: Buf = .{};
            try key.buf(g.a, try g.wrapped("boink_str", kc));
            const at = try g.envIdx(0);
            const pin_on = try g.windowHandler(pin.in, we.span.start, try g.print("{s}, window pin", .{pin.in}), plines, try g.print("Lift.window_pinned({s}, {s}, {s})", .{ wexpr, key.text.items, at }), wbits);
            g.table = .acts;
            const unpin_on = try g.windowHandler(pin.out, we.span.start, try g.print("{s}, window unpin", .{pin.out}), &.{}, try g.print("Lift.window_unpinned({s}, {s})", .{ wexpr, try g.envIdx(0) }), wbits);
            var attrs: std.ArrayList(AttrIR) = .empty;
            try attrs.appendSlice(g.a, item.el.attrs);
            try attrs.append(g.a, .{ .on = pin_on });
            try attrs.append(g.a, .{ .on = unpin_on });
            item.el.attrs = try attrs.toOwnedSlice(g.a);
        }
        g.popItemScope(before);
        const branches = try g.a.alloc(VNode, 2);
        branches[0] = item;
        branches[1] = try g.spacerNode(sp, gap);
        const sw = try g.a.create(VNode);
        sw.* = .{ .switch_ = .{ .hole = at_place, .branches = branches, .wrap = true } };
        try g.indexNote(keys, id);
        // The edge keys of the window (MC4b): a row that crosses the window edge plays nothing.
        const edges = try Plan.hole(g, &g.texts, .texts, "window_edges", "window edges", ea, kb, info.keep, list, wexpr, keyfn, ldeps, false);
        try out.append(g.a, .{ .each = .{ .keys = keys, .by = by, .kid = sw, .ix = try g.indexMark(id), .edges = edges } });
        const bottom = try Plan.hole(g, &g.texts, .texts, "window_bottom", "window bottom", ea, kb, info.keep, list, wexpr, keyfn, ldeps, true);
        try out.append(g.a, try g.spacerNode(sp, bottom));
        try g.ex_leaves.append(g.a, .{ .pos = we.span.start, .kind = "window", .what = try g.print("{s}: scroll box <{s}>, spacer <{s}>", .{ we.span.text(g.src), box.tag.text(g.src), sp.tag }), .deps = wbits });
        try g.lowerElse(out, ea, id, pre);
    }

    /// The kind of a switch op: 3 for the place switch of a windowed each (a wrapper that
    /// is not a block for transitions, EI1), else 0.
    fn switchKind(sw: @FieldType(VNode, "switch_")) u32 {
        return if (sw.wrap) 3 else 0;
    }

    fn single(g: *Gen, nodes: []VNode, pos: u32, what: []const u8) E!VNode {
        if (nodes.len == 1) return nodes[0];
        if (nodes.len == 0) return .{ .text = "\"\"" };
        return g.fail(pos, "ONE ROOT", "The body of {s} must be one element or block (version 1): it has {d} roots. Wrap them in one element, for example `<div>...</div>`.", .{ what, nodes.len });
    }

    /// The list of each `id` read from `mv`: `m.todos`, `boink_item_0(m, env, d).tags`.
    fn listExpr(g: *Gen, id: u32, mv: []const u8) ![]const u8 {
        return g.readPlace(g.eaches.items[id].src, mv);
    }

    // ---- P8: emit ----

    fn emitTree(g: *Gen, o: *Buf, n: VNode) E!void {
        if (isFlat(n)) return g.flat(o, n);
        const lit = (try g.scopeFor(n)) orelse return g.emitBare(o, n);
        const saved = g.view_scope;
        g.view_scope = lit;
        defer g.view_scope = saved;
        try o.f(g.a, "boink_scope(\n\t\"{s}\",\n", .{lit});
        var kb: Buf = .{};
        try g.emitBare(&kb, n);
        try kb.s(g.a, ",");
        try g.indentedN(o, kb, 1);
        try o.s(g.a, ")");
    }

    /// A child of an element: a text hole has the element's scope (`viewScope`), or its own
    /// when `own` (`ownTexts`).
    fn emitKid(g: *Gen, o: *Buf, own: bool, kid: VNode) E!void {
        if (kid == .text_of and !own) return g.flatBare(o, kid);
        return g.emitTree(o, kid);
    }

    /// The root of a switch branch: it compiles alone, so the scope in effect is the root.
    /// In a component the branch is bounded under the write base (LC1b): the scope in
    /// effect is the switch's.
    fn emitBranch(g: *Gen, o: *Buf, n: VNode) E!void {
        const saved = g.view_scope;
        if (!g.component) g.view_scope = "/";
        defer g.view_scope = saved;
        try g.emitTree(o, n);
    }

    fn emitBare(g: *Gen, o: *Buf, n: VNode) E!void {
        switch (n) {
            .el => |el| {
                try o.f(g.a, "{s}(\n\t\"{s}\",\n\t[", .{ g.opts.schema.builder.call, el.tag });
                try g.attrList(o, el.attrs);
                const own = g.ownTexts(el);
                if (hasSlotKid(el.kids)) {
                    try o.s(g.a, "],\n");
                    var kb: Buf = .{};
                    try g.slotKids(&kb, el.kids, own, false);
                    try kb.s(g.a, ",");
                    try g.indentedN(o, kb, 1);
                    try o.s(g.a, ")");
                } else {
                    try o.s(g.a, "],\n\t[\n");
                    for (el.kids) |kid| {
                        var kb: Buf = .{};
                        try g.emitKid(&kb, own, kid);
                        try kb.s(g.a, ",");
                        try g.indentedN(o, kb, 2);
                    }
                    try o.s(g.a, "\t],\n)");
                }
            },
            .show => |s| try g.call(o, "Show", &.{try g.tRef(s.hole)}, s.kid.*),
            .each => |e| if (e.ix.len > 0 and g.markLabels()) {
                // The index mark (IX1) before the stored mark or the each: no scope of its own.
                g.used_scope = true;
                try o.f(g.a, "boink_scope(\n\t\"{s}\",\n", .{e.ix});
                var kb: Buf = .{};
                var bare = e;
                bare.ix = "";
                try g.emitBare(&kb, .{ .each = bare });
                try kb.s(g.a, ",");
                try g.indentedN(o, kb, 1);
                try o.s(g.a, ")");
            } else if (e.stored and g.viewLabels()) {
                // The stored mark (W5) right before the each: no scope of its own.
                try o.s(g.a, "boink_scope(\n\t\"=\",\n");
                var kb: Buf = .{};
                try g.eachCall(&kb, e);
                try kb.s(g.a, ",");
                try g.indentedN(o, kb, 1);
                try o.s(g.a, ")");
            } else try g.eachCall(o, e),
            .key => |k| {
                try o.f(g.a, "Switch(\n\t1,\n\t{s},\n\t|_|\n", .{try g.tRef(k.hole)});
                var kb: Buf = .{};
                try g.emitBranch(&kb, k.kid.*);
                try kb.s(g.a, ",");
                try g.indentedN(o, kb, 2);
                try o.s(g.a, ")");
            },
            .switch_ => |sw| {
                const kn = try g.keyName();
                g.key_depth += 1;
                defer g.key_depth -= 1;
                // One branch (a `{#match}` with one case): no `if`, the key is not read.
                if (sw.branches.len == 1) {
                    try o.f(g.a, "Switch(\n\t{d},\n\t{s},\n\t|_{s}|\n", .{ switchKind(sw), try g.tRef(sw.hole), kn });
                    var kb: Buf = .{};
                    try g.emitBranch(&kb, sw.branches[0]);
                    try kb.s(g.a, ",");
                    try g.indentedN(o, kb, 2);
                    try o.s(g.a, ")");
                    return;
                }
                try o.f(g.a, "Switch(\n\t{d},\n\t{s},\n\t|{s}|\n", .{ switchKind(sw), try g.tRef(sw.hole), kn });
                for (sw.branches, 0..) |br, i| {
                    if (i == 0) try o.f(g.a, "\t\tif {s} == \"0\" {{\n", .{kn}) else if (i + 1 < sw.branches.len) try o.f(g.a, "\t\t}} else if {s} == \"{d}\" {{\n", .{ kn, i }) else try o.s(g.a, "\t\t} else {\n");
                    var kb: Buf = .{};
                    try g.emitBranch(&kb, br);
                    try g.indentedN(o, kb, 3);
                }
                try o.s(g.a, "\t\t},\n)");
            },
            .await_ => |x| {
                try o.f(g.a, "Await(\n\t{s},\n", .{try g.tRef(g.awaits.items[x.id].key)});
                var kb: Buf = .{};
                try g.emitTree(&kb, x.pending.*);
                try kb.s(g.a, ",");
                try g.indentedN(o, kb, 1);
                try o.f(g.a, "\t{s},\n)", .{try g.awaitStart(x.id)});
            },
            .text, .text_of, .raw, .comp, .sub, .slot, .note => unreachable,
        }
    }

    /// The kids of `el` with a slot among them (JF7): lists joined by `concat`, a slot's
    /// list in its place. `flat`: each kid as `flatBare` writes it, else as `emitKid`.
    fn slotKids(g: *Gen, o: *Buf, kids: []const VNode, own: bool, flat_: bool) E!void {
        const Open = enum { none, first, concat };
        var open: Open = .none;
        var started = false;
        var n_in: usize = 0;
        for (kids) |kid| {
            if (kid == .slot) {
                switch (open) {
                    .none => {},
                    .first => try o.s(g.a, "]"),
                    .concat => try o.s(g.a, "])"),
                }
                open = .none;
                if (started) try o.s(g.a, ".concat(");
                try g.slotView(o, kid.slot);
                if (started) try o.s(g.a, ")");
                started = true;
                continue;
            }
            if (open == .none) {
                try o.s(g.a, if (started) ".concat([" else "[");
                open = if (started) .concat else .first;
                started = true;
                n_in = 0;
            }
            if (n_in > 0) try o.s(g.a, ", ");
            n_in += 1;
            var kb: Buf = .{};
            if (flat_) {
                if (kid == .text_of and !own) try g.flatBare(&kb, kid) else try g.flat(&kb, kid);
            } else try g.emitKid(&kb, own, kid);
            try o.buf(g.a, kb);
        }
        switch (open) {
            .none => {},
            .first => try o.s(g.a, "]"),
            .concat => try o.s(g.a, "])"),
        }
    }

    /// A slot in the view (JF7): the list the use gave, its fallback when it gave none. At
    /// the root of a block, its one root, or the fallback, or an empty text.
    fn slotView(g: *Gen, o: *Buf, sl: @FieldType(VNode, "slot")) E!void {
        const name = g.own_slots[sl.idx].name;
        if (sl.site) |site| {
            // A dynamic slot (C4): the use's function of the arguments and the env depth.
            const dcall = try g.print("(boink_sl.{s})({s})", .{ name, try g.siteCallView(site) });
            if (sl.root) {
                try o.f(g.a, "({s}.first() ?? ", .{dcall});
                if (sl.fallback) |f| try g.emitTree(o, f[0]) else try o.s(g.a, "View.text(\"\")");
                return o.s(g.a, ")");
            }
            const f = sl.fallback orelse return o.s(g.a, dcall);
            try o.f(g.a, "(match {s} {{ [] => [", .{dcall});
            for (f, 0..) |n, k| {
                if (k > 0) try o.s(g.a, ", ");
                try g.emitTree(o, n);
            }
            return o.s(g.a, "], boink_l => boink_l })");
        }
        if (sl.root) {
            try o.f(g.a, "(boink_sl.{s}.first() ?? ", .{name});
            if (sl.fallback) |f| try g.emitTree(o, f[0]) else try o.s(g.a, "View.text(\"\")");
            try o.s(g.a, ")");
            return;
        }
        const f = sl.fallback orelse return o.f(g.a, "boink_sl.{s}", .{name});
        try o.f(g.a, "(if boink_sl.{s}.is_empty() [", .{name});
        for (f, 0..) |n, k| {
            if (k > 0) try o.s(g.a, ", ");
            try g.emitTree(o, n);
        }
        try o.f(g.a, "] else boink_sl.{s})", .{name});
    }

    /// A use of a component with slots (JF7): the view call with the slot record, each root
    /// of the content with the marks of `contentList` (an app: the label scope `/`, no write
    /// base; a component: its slot mark). A forwarded slot is joined in its place (C3).
    fn compView(g: *Gen, o: *Buf, c: @FieldType(VNode, "comp"), give: []const Give) E!void {
        if (c.base) |wb| try o.f(g.a, "Keyed(\"\\u(2){s}\", ", .{wb});
        try o.buf(g.a, c.view);
        try o.s(g.a, ", { ");
        for (give, 0..) |gv, i| {
            if (i > 0) try o.s(g.a, ", ");
            try o.f(g.a, "{s}: ", .{gv.name});
            const roots = gv.roots orelse {
                try o.s(g.a, if (gv.dyn) "|_boink_ar, _boink_dk| []" else "[]");
                continue;
            };
            // A dynamic slot (C4): a function of the arguments and the env depth; its frame
            // `boink_cf<N>` is the content's `boink_cn`.
            const vcn = g.view_cn;
            defer g.view_cn = vcn;
            if (gv.dyn) {
                const n = g.view_cn_n;
                g.view_cn_n += 1;
                const outer = if (vcn) |v| v[0 .. v.len - 2] else "boink_cd";
                const upd = if (gv.arg) |ai| try g.print("{{ ..{s}, k: boink_dk{d}, a{d}: boink_ar{d} }}", .{ outer, n, ai, n }) else try g.print("{{ ..{s}, k: boink_dk{d} }}", .{ outer, n });
                const cf = try g.print("boink_cf{d}", .{n});
                g.view_cn = try g.print("{s}, ", .{cf});
                var cb: Buf = .{};
                try g.contentRoots(&cb, roots);
                // Content that reads no frame (static content) is a function of nothing (C8):
                // an unused `boink_cf<N>` is a Roc warning.
                if (!hasIdent(cb.text.items, cf)) {
                    try o.s(g.a, "|_boink_ar, _boink_dk| ");
                    try o.buf(g.a, cb);
                    continue;
                }
                try o.f(g.a, "|{s}boink_ar{d}, boink_dk{d}| (|{s}| ", .{ if (gv.arg == null) "_" else "", n, n, cf });
                try o.buf(g.a, cb);
                try o.f(g.a, ")({s})", .{upd});
                continue;
            }
            try g.contentRoots(o, roots);
        }
        try o.s(g.a, " })");
        if (c.base != null) try o.s(g.a, ")");
    }

    /// The roots of a content in the view: runs of roots in `[...]`, joined with the
    /// forwarded slots by `concat`.
    fn contentRoots(g: *Gen, o: *Buf, roots: []const VNode) E!void {
        const saved = g.view_scope;
        defer g.view_scope = saved;
        var open = false;
        var started = false;
        var n_in: usize = 0;
        for (roots) |r| {
            if (r == .slot) {
                if (open) try o.s(g.a, if (started) "])" else "]");
                if (started or open) try o.s(g.a, ".concat(");
                try g.slotView(o, r.slot);
                if (started or open) try o.s(g.a, ")");
                open = false;
                started = true;
                continue;
            }
            if (!open) {
                try o.s(g.a, if (started) ".concat([" else "[");
                open = true;
                n_in = 0;
            }
            if (n_in > 0) try o.s(g.a, ", ");
            n_in += 1;
            if (g.component) {
                try o.f(g.a, "Keyed(\"\\u(3){s}\", ", .{g.opts.module});
                try g.emitTree(o, r);
                try o.s(g.a, ")");
            } else {
                g.view_scope = "/";
                try o.s(g.a, "Keyed(\"\\u(1)/\", Keyed(\"\\u(2)/\", ");
                try g.emitTree(o, r);
                try o.s(g.a, "))");
            }
        }
        if (open) try o.s(g.a, if (started) "])" else "]");
    }

    /// The start of await `id` (AW3): `boink_await_{id}` at the root, else a `boink_start`
    /// call over the values of the parts around it.
    fn awaitStart(g: *Gen, id: u32) E![]const u8 {
        const aw = g.awaits.items[id];
        if (aw.outer == null) return if (g.component) g.print("boink_await_{d}(boink_step, boink_props)", .{id}) else g.print("boink_await_{d}", .{id});
        return g.startCall(id);
    }

    /// `boink_start(task, then, catch)` of await `id`: the functions over the part values
    /// around it, if any.
    fn startCall(g: *Gen, id: u32) E![]const u8 {
        const aw = g.awaits.items[id];
        // In a component (AW6.3) the task and the parts take `scope, props` first.
        const vs = try g.partArgs(try g.partChain(aw.outer));
        const outer = if (g.component) try g.print("boink_step, boink_props{s}{s}", .{ if (vs.len > 0) ", " else "", vs }) else vs;
        const task = if (outer.len == 0) try g.print("boink_task_{d}", .{id}) else try g.print("|boink_m, boink_env, boink_d| boink_task_{d}({s}, boink_m, boink_env, boink_d)", .{ id, outer });
        var parts: [2][]const u8 = undefined;
        for ([_]?u32{ aw.then_, aw.catch_ }, 0..) |op, k| parts[k] = if (op) |p|
            (if (outer.len == 0) try g.print("boink_part_{d}", .{p}) else try g.print("|boink_r| boink_part_{d}({s}, boink_r)", .{ p, outer }))
        else
            "|_| View.text(\"\")";
        return g.print("boink_start({s}, {s}, {s})", .{ task, parts[0], parts[1] });
    }

    fn eachCall(g: *Gen, o: *Buf, e: @FieldType(VNode, "each")) E!void {
        // A windowed each (MC4b): the window mark, then `EachBy` with the edges hole (kind 2,
        // or the kind of its `by`, whose watched hole the engine does not call).
        if (e.edges) |ed| {
            g.used_scope = true;
            var kb: Buf = .{};
            try g.call(&kb, "EachBy", &.{ try g.print("{d}", .{if (e.by) |by| by.kind else 2}), try g.kRef(e.keys), try g.tRef(ed) }, e.kid.*);
            try kb.s(g.a, ",");
            try o.s(g.a, "boink_scope(\n\t\"~\",\n");
            try g.indentedN(o, kb, 1);
            try o.s(g.a, ")");
            return;
        }
        if (e.by) |by|
            try g.call(o, "EachBy", &.{ try g.print("{d}", .{by.kind}), try g.kRef(e.keys), try g.tRef(by.hole) }, e.kid.*)
        else
            try g.call(o, "Each", &.{try g.kRef(e.keys)}, e.kid.*);
    }

    /// The key parameter of a `Switch` lambda at this depth (`key_depth`).
    fn keyName(g: *Gen) ![]const u8 {
        return if (g.key_depth == 0) "boink_key" else g.print("boink_key{d}", .{g.key_depth});
    }

    fn call(g: *Gen, o: *Buf, name: []const u8, args: []const []const u8, kid: VNode) E!void {
        try o.f(g.a, "{s}(\n", .{name});
        for (args) |x| try o.f(g.a, "\t{s},\n", .{x});
        var kb: Buf = .{};
        try g.emitTree(&kb, kid);
        try kb.s(g.a, ",");
        try g.indentedN(o, kb, 1);
        try o.s(g.a, ")");
    }

    /// Append `b` with `n` more tabs on each non-empty line (keeping its runs), then a newline.
    fn indentedN(g: *Gen, o: *Buf, b: Buf, n: usize) !void {
        const t = b.text.items;
        var p: usize = 0;
        while (true) {
            const nl = std.mem.indexOfScalarPos(u8, t, p, '\n') orelse t.len;
            if (nl > p) try o.text.appendNTimes(g.a, '\t', n);
            const base: u32 = @intCast(o.text.items.len);
            for (b.runs.items) |r| if (r.at >= p and r.at < nl) try o.runs.append(g.a, .{ .at = base + (r.at - @as(u32, @intCast(p))), .src = r.src, .len = r.len });
            try o.s(g.a, t[p..nl]);
            try o.s(g.a, "\n");
            if (nl >= t.len) break;
            p = nl + 1;
        }
    }

    fn attrList(g: *Gen, o: *Buf, attrs: []const AttrIR) !void {
        for (attrs, 0..) |at, i| {
            if (i > 0) try o.s(g.a, ", ");
            if (at == .call) try o.buf(g.a, at.call) else try o.s(g.a, try g.attrText(at));
        }
    }

    fn flat(g: *Gen, o: *Buf, n: VNode) E!void {
        const lit = (try g.scopeFor(n)) orelse return g.flatBare(o, n);
        const saved = g.view_scope;
        g.view_scope = lit;
        defer g.view_scope = saved;
        try o.f(g.a, "boink_scope(\"{s}\", ", .{lit});
        try g.flatBare(o, n);
        try o.s(g.a, ")");
    }

    fn flatBare(g: *Gen, o: *Buf, n: VNode) E!void {
        switch (n) {
            .el => |el| {
                try o.f(g.a, "{s}(\"{s}\", [", .{ g.opts.schema.builder.call, el.tag });
                try g.attrList(o, el.attrs);
                const own = g.ownTexts(el);
                if (hasSlotKid(el.kids)) {
                    try o.s(g.a, "], ");
                    try g.slotKids(o, el.kids, own, true);
                    try o.s(g.a, ")");
                } else {
                    try o.s(g.a, "], [");
                    for (el.kids, 0..) |kid, i| {
                        if (i > 0) try o.s(g.a, ", ");
                        if (kid == .text_of and !own) try g.flatBare(o, kid) else try g.flat(o, kid);
                    }
                    try o.s(g.a, "])");
                }
            },
            .text => |t| try o.f(g.a, "View.text({s})", .{t}),
            .text_of => |h| try o.f(g.a, "TextOf({s})", .{try g.tRef(h)}),
            .show => |s| {
                try o.f(g.a, "Show({s}, ", .{try g.tRef(s.hole)});
                try g.flat(o, s.kid.*);
                try o.s(g.a, ")");
            },
            .each => |e| {
                const ix = e.ix.len > 0 and g.markLabels();
                const mark = e.stored and g.viewLabels();
                if (ix) {
                    g.used_scope = true;
                    try o.f(g.a, "boink_scope(\"{s}\", ", .{e.ix});
                }
                if (mark) try o.s(g.a, "boink_scope(\"=\", ");
                if (e.edges) |ed| {
                    // A windowed each (MC4b): the window mark and the edges hole.
                    g.used_scope = true;
                    try o.f(g.a, "boink_scope(\"~\", EachBy({d}, {s}, {s}, ", .{ if (e.by) |by| by.kind else 2, try g.kRef(e.keys), try g.tRef(ed) });
                } else if (e.by) |by| try o.f(g.a, "EachBy({d}, {s}, {s}, ", .{ by.kind, try g.kRef(e.keys), try g.tRef(by.hole) }) else try o.f(g.a, "Each({s}, ", .{try g.kRef(e.keys)});
                try g.flat(o, e.kid.*);
                if (e.edges != null) try o.s(g.a, ")");
                try o.s(g.a, if (mark) "))" else ")");
                if (ix) try o.s(g.a, ")");
            },
            .key => |k| {
                try o.f(g.a, "Switch(1, {s}, |_| ", .{try g.tRef(k.hole)});
                const saved = g.view_scope;
                if (!g.component) g.view_scope = "/";
                defer g.view_scope = saved;
                try g.flat(o, k.kid.*);
                try o.s(g.a, ")");
            },
            .raw => |b| try o.buf(g.a, b.buf),
            .comp => |c| if (c.give) |gv| try g.compView(o, c, gv) else try o.buf(g.a, c.view),
            .slot => |sl| try g.slotView(o, sl),
            .sub => |x| try o.s(g.a, try g.subText(x)),
            .note => |nt| try g.noteView(o, nt.text, nt.root, nt.path),
            // Not flat (`isFlat`): `emitTree` gives them to `emitBare`, which writes the
            // `Switch` and the `Await` (AW6.1a: in the view lowering too, in its key scope).
            .switch_, .await_ => unreachable,
        }
    }

    /// FM14: `Sub("note", "", Hole(0, "", |boink_m, _boink_env, _boink_d| boink_orphans(boink_m.F, "F", [keys])))`:
    /// the key patterns of every bind of the form in the template (`rows.*.label`).
    fn noteView(g: *Gen, o: *Buf, text: []const u8, root: []const u8, path: []const []const u8) !void {
        try o.f(g.a, "Sub(\"note\", \"\", Hole(0, \"\", |boink_m, _boink_env, _boink_d| boink_orphans(boink_m.{s}", .{root});
        for (path) |s| try o.f(g.a, ".{s}", .{s});
        try o.f(g.a, ", {s}, [", .{try g.strLit(text)});
        var first = true;
        for (g.form_keys.items) |k| {
            if (!std.mem.eql(u8, k.form, text)) continue;
            if (!first) try o.s(g.a, ", ");
            first = false;
            try o.s(g.a, try g.strLit(k.pattern));
        }
        try o.s(g.a, "])))");
    }

    fn emitArms(g: *Gen, o: *Out, table: []const Arm, part: ?u32) !void {
        for (table, 0..) |arm, k| {
            if (!std.meta.eql(arm.part, part)) continue;
            var c: std.ArrayList(u8) = .empty;
            try c.print(g.a, "# {s} {s}", .{ try g.locStr(arm.loc), arm.what });
            for (arm.also.items) |l| try c.print(g.a, ", also {s}", .{try g.locStr(l)});
            try o.ln(g.a, 2, c.items);
            if (arm.lines.len == 0 and !arm.result.multiLine()) {
                var b: Buf = .{};
                try b.f(g.a, "{d} => ", .{k});
                try b.buf(g.a, arm.result);
                try o.lines(g.a, 2, b);
            } else {
                try o.ln(g.a, 2, try g.print("{d} => {{", .{k}));
                for (arm.lines) |l| try o.lines(g.a, 3, l);
                try o.lines(g.a, 3, arm.result);
                try o.ln(g.a, 2, "}");
            }
        }
    }

    /// The code of the `{#await}` blocks (AW3): the tables of each part (their functions
    /// take the part values), each part's view, each task, the starts, and `boink_start`.
    fn emitAwaits(g: *Gen, o: *Out) E!void {
        const a = g.a;
        const M = g.model;
        try o.ln(a, 0, "");
        try o.ln(a, 0, "# ---- {#await} (docs/BOINK_TASK_WRITES.md 4.2) ----");
        // The task binds its inputs at the start (D3, AW9.2): the start gets the model, the env
        // of the await's block and the depth from the host's call (`View.Await`, as `Ctx.Act`).
        try o.ln(a, 0, "# The start of an await's task, as `View.await`: when the host starts it (the key is new),");
        try o.ln(a, 0, "# the task binds the names it reads from the model and the env of the call (the items");
        try o.ln(a, 0, "# around the await), runs with `Io.effects` (it writes nothing), and its end settles the");
        try o.ln(a, 0, "# part of its value or of its error. A canceled task settles nothing.");
        // A component's module names no root model (AW6.3): no annotation; the use types it.
        if (!g.component) try o.ln(a, 0, try g.print("boink_start : ({s}, List(U64), U64 -> (Io({{}}) => Try(v, [Canceled, ..e]))), (v -> View({s})), ([Canceled, ..e] -> View({s})) -> ({s}, List(U64), U64, Str, Ctx({s}), (View({s}) => {{}}) => {{}})", .{ M, M, M, M, M, M }));
        try o.ln(a, 0, "boink_start = |boink_job, boink_then, boink_catch| |boink_m, boink_env, boink_d, _boink_k, boink_ctx, boink_settle!| {");
        try o.ln(a, 1, "boink_task! = boink_job(boink_m, boink_env, boink_d)");
        try o.ln(a, 1, "boink_ctx.run!(");
        try o.ln(a, 2, "|boink_io|");
        try o.ln(a, 3, "match boink_task!(Io.effects(boink_io)) {");
        try o.ln(a, 4, "Ok(boink_r) => {");
        try o.ln(a, 5, "boink_settle!(boink_then(boink_r))");
        try o.ln(a, 5, "Ok({})");
        try o.ln(a, 4, "}");
        try o.ln(a, 4, "Err(Canceled) => Err(Canceled)");
        try o.ln(a, 4, "Err(boink_e) => {");
        try o.ln(a, 5, "boink_settle!(boink_catch(boink_e))");
        try o.ln(a, 5, "Ok({})");
        try o.ln(a, 4, "}");
        try o.ln(a, 3, "},");
        try o.ln(a, 1, ")");
        try o.ln(a, 0, "}");
        for (g.awaits.items, 0..) |aw, id| {
            const loc = try g.locStr(aw.pos);
            try o.ln(a, 0, "");
            try o.ln(a, 0, try g.print("# {s} {s}: the task, with the names it reads from the model at its start", .{ loc, try g.shortText(g.src[aw.pos..aw.task.end]) }));
            var body: Buf = .{};
            for (aw.task_lines) |l| {
                try body.buf(a, l);
                try body.s(a, "\n");
            }
            try body.copy(a, aw.task.buf, aw.task.start, aw.task.end, aw.task.mapped);
            const chain = try g.partChain(aw.outer);
            const vs = try g.partParams(chain, body.text.items);
            // Every task takes the model, the env and the depth of its start (AW9.2): a task that
            // reads an item reads it from them (AW6.2), a task of the model reads its names.
            const bt = body.text.items;
            const un = struct {
                fn f(t: []const u8, w: []const u8) []const u8 {
                    return if (usesWord(t, w)) "" else "_";
                }
            }.f;
            // In a component (AW6.3) the task reads the component's binds and props through
            // `props`, and its items above `step`.
            const sp = if (g.component) try g.print("{s}boink_step, {s}boink_props, ", .{ un(bt, "boink_step"), un(bt, "boink_props") }) else "";
            const head = try g.print("boink_task_{d} = |{s}{s}{s}{s}boink_m, {s}boink_env, {s}boink_d|", .{ id, sp, vs, if (vs.len > 0) ", " else "", un(bt, "boink_m"), un(bt, "boink_env"), un(bt, "boink_d") });
            if (aw.task_lines.len == 0) {
                var b: Buf = .{};
                try b.f(a, "{s} ", .{head});
                try b.copy(a, aw.task.buf, aw.task.start, aw.task.end, aw.task.mapped);
                try o.lines(a, 0, b);
            } else {
                try o.ln(a, 0, try g.print("{s} {{", .{head}));
                for (aw.task_lines) |l| try o.lines(a, 1, l);
                var b: Buf = .{};
                try b.copy(a, aw.task.buf, aw.task.start, aw.task.end, aw.task.mapped);
                try o.lines(a, 1, b);
                try o.ln(a, 0, "}");
            }
            if (aw.outer == null) {
                try o.ln(a, 0, "");
                // In a component, a function of `scope, props`: each use has its own start.
                try o.ln(a, 0, try g.print("boink_await_{d} = {s}{s}", .{ id, if (g.component) "|boink_step, boink_props| " else "", try g.startCall(@intCast(id)) }));
            }
        }
        const Tbl = struct { list: []const Arm, name: []const u8, extra: []const u8, what: []const u8 };
        for (g.parts.items, 0..) |pt, pid| {
            const p: u32 = @intCast(pid);
            const chain = try g.partChain(p);
            try o.ln(a, 0, "");
            try o.ln(a, 0, try g.print("# ---- {s} {s}: the part's tables and view; `boink_v{d}` is its value ----", .{ if (pt.then_) "{:then}" else "{:catch}", try g.locStr(pt.pos), p }));
            const tbls = [_]Tbl{
                .{ .list = g.texts.items, .name = try g.print("boink_texts_p{d}", .{p}), .extra = "", .what = "text hole" },
                .{ .list = g.keys.items, .name = try g.print("boink_keys_p{d}", .{p}), .extra = "", .what = "keys hole" },
                .{ .list = g.acts.items, .name = try g.print("boink_acts_p{d}", .{p}), .extra = "boink_ev", .what = "handler" },
                .{ .list = g.acts_with.items, .name = try g.print("boink_acts_with_p{d}!", .{p}), .extra = "boink_ev boink_ctx", .what = "handler" },
            };
            for (tbls) |t| {
                var text: std.ArrayList(u8) = .empty;
                var n: usize = 0;
                for (t.list) |arm| if (std.meta.eql(arm.part, @as(?u32, p))) {
                    n += 1;
                    for (arm.lines) |l| {
                        try text.appendSlice(a, l.text.items);
                        try text.append(a, '\n');
                    }
                    try text.appendSlice(a, arm.result.text.items);
                    try text.append(a, '\n');
                };
                if (n == 0) continue;
                var ps: std.ArrayList(u8) = .empty;
                try ps.appendSlice(a, "boink_i, ");
                if (g.component) for ([_][]const u8{ "boink_step", "boink_props" }) |w| try ps.print(a, "{s}{s}, ", .{ if (usesWord(text.items, w)) "" else "_", w });
                try ps.appendSlice(a, try g.partParams(chain, text.items));
                var names = std.mem.splitScalar(u8, "boink_m boink_env boink_d", ' ');
                while (names.next()) |w| try ps.print(a, ", {s}{s}", .{ if (usesWord(text.items, w)) "" else "_", w });
                var ex = std.mem.tokenizeScalar(u8, t.extra, ' ');
                while (ex.next()) |w| try ps.print(a, ", {s}{s}", .{ if (usesWord(text.items, w)) "" else "_", w });
                try o.ln(a, 0, "");
                try g.partTable(o, t.name, null, ps.items, t.list, t.what, p);
            }
            // The part's view with its labels (AW5): the root in the scope `/@part`. In a
            // component (AW14b) no root scope: the part is bounded under the use's write base
            // (LC1b), so its root is in its await's scope; its nodes have relative labels, and
            // a node that reads only part values is in `/@part`.
            const C = g.component;
            const saved = .{ g.part_tree, g.view_scope };
            g.part_tree = true;
            if (C) {
                g.view_scope = try g.partRootScope(pt.await_);
            } else {
                g.view_scope = "/@part";
                g.used_scope = true;
            }
            try g.ex_scopes.append(a, if (C)
                .{ .pos = pt.pos, .what = if (pt.then_) "{:then} part" else "{:catch} part", .deps = 0, .verb = "reads", .note = "its root is in the scope of its `{#await}`: a hole that reads only part values is in `/@part`" }
            else
                .{ .pos = pt.pos, .what = if (pt.then_) "{:then} part" else "{:catch} part", .deps = 0, .verb = "reads", .note = "its root scope `/@part`: a hole that reads only part values reads nothing a field write changes" });
            var kb: Buf = .{};
            try g.emitTree(&kb, pt.tree);
            g.part_tree = saved[0];
            g.view_scope = saved[1];
            var tb: Buf = .{};
            if (C) {
                tb = kb;
            } else {
                try kb.s(a, ",");
                try tb.s(a, "boink_scope(\n\t\"/@part\",\n");
                try g.indentedN(&tb, kb, 1);
                try tb.s(a, ")");
            }
            var pp: std.ArrayList(u8) = .empty;
            if (C) for ([_][]const u8{ "boink_step", "boink_props" }) |w| try pp.print(a, "{s}{s}, ", .{ if (usesWord(tb.text.items, w)) "" else "_", w });
            try pp.appendSlice(a, try g.partParams(chain, tb.text.items));
            try o.ln(a, 0, "");
            try o.ln(a, 0, try g.print("boink_part_{d} = |{s}|", .{ p, pp.items }));
            try g.treeLines(o, tb);
        }
    }

    fn emitCopy(g: *Gen, o: *Out, span: parse.Span, indent: usize) !void {
        var b: Buf = .{};
        try b.copy(g.a, g.src, span.start, span.end, true);
        try o.lines(g.a, indent, b);
    }

    /// The parameters of a match function: `boink_i, m, env, d` (with `_` for unused ones).
    fn params(g: *Gen, t: Table) ![]const u8 {
        const k = @backingInt(t);
        const env = g.envParams(k);
        // C4: `boink_cn` after the props, in a module with content for a dynamic slot.
        const cn: []const u8 = if (!g.cn) "" else if (g.uses_cn[k]) "boink_cn, " else "_boink_cn, ";
        if (!g.component) return g.print("boink_i, {s}boink_m, {s}", .{ cn, env });
        return g.print("boink_i, {s}, {s}, {s}boink_m, {s}", .{ if (g.uses_scope[k]) "boink_step" else "_boink_step", if (g.uses_props[k]) "boink_props" else "_boink_props", cn, env });
    }

    /// The annotation of table `name` of a component, with parameters `ps`, when it reads
    /// its props (F4, CB1): the props record, each bindable prop a `Scope` of its field's type
    /// in `Binds`, each value prop `_`. Without it Roc gives a number literal of a write the
    /// type `Dec` (`n = n + 1`, `n = 0`), and `roc check` fails at the use, where the place
    /// has its type.
    fn scopeSig(g: *Gen, name: []const u8, ps: []const u8) !?[]const u8 {
        if (!g.component or g.fields.len == 0) return null;
        var o: std.ArrayList(u8) = .empty;
        var read = false;
        var it = std.mem.splitSequence(u8, ps, ", ");
        while (it.next()) |p| {
            if (o.items.len > 0) try o.appendSlice(g.a, ", ");
            if (std.mem.eql(u8, p, "boink_props")) {
                read = true;
                try o.appendSlice(g.a, "{ ");
                for (g.fields, 0..) |fl, i| try o.print(g.a, "{s}{s} : {{ get : _, List(U64), U64 -> {s}, over : _, List(U64), U64, ({s} -> {s}) -> _, modes : _ }}", .{ if (i == 0) "" else ", ", fl.name, fl.ty, fl.ty, fl.ty });
                for (g.props) |pr| try o.print(g.a, ", {s} : _", .{pr.name});
                try o.appendSlice(g.a, " }");
            } else try o.append(g.a, '_');
        }
        if (!read) return null;
        try o.print(g.a, " {s} _", .{if (name[name.len - 1] == '!') "=>" else "->"});
        return o.items;
    }

    fn table_(g: *Gen, o: *Out, name: []const u8, sig: ?[]const u8, ps: []const u8, arms: []const Arm, what: []const u8) !void {
        return g.partTable(o, name, sig, ps, arms, what, null);
    }

    fn partTable(g: *Gen, o: *Out, name: []const u8, sig: ?[]const u8, ps0: []const u8, arms: []const Arm, what: []const u8, part: ?u32) !void {
        var ps = ps0;
        var text: std.ArrayList(u8) = .empty;
        if (part == null) for (arms) |arm| if (arm.part == null) {
            for (arm.lines) |l| {
                try text.appendSlice(g.a, l.text.items);
                try text.append(g.a, '\n');
            }
            try text.appendSlice(g.a, arm.result.text.items);
            try text.append(g.a, '\n');
        };
        // BG1: the model, `_m` when no arm reads it (an `{#each}`'s outer-fields hole alone, `0 => ""`).
        if (part == null and !usesWord(text.items, "boink_m")) if (std.mem.indexOf(u8, ps, ", boink_m, ")) |at| {
            ps = try g.print("{s}, _boink_m, {s}", .{ ps[0..at], ps[at + ", boink_m, ".len ..] });
        };
        // With awaits, the arms of the parts are in tables of their own (AW3), and the
        // per-table use marks count them: scan the arms of the root table instead.
        if (part == null and g.parts.items.len > 0) {
            const env: []const u8 = if (usesWord(text.items, "boink_env")) "boink_env, boink_d" else if (usesWord(text.items, "boink_d")) "_boink_env, boink_d" else "_boink_env, _boink_d";
            // In a component (AW6.3) `scope` and `props` too: the part arms mark them.
            if (g.component) for ([_][]const u8{ "boink_step", "boink_props" }) |w| {
                const want = try g.print("{s}{s}, ", .{ if (usesWord(text.items, w)) "" else "_", w });
                for ([_][]const u8{ try g.print("_{s}, ", .{w}), try g.print("{s}, ", .{w}) }) |have| if (std.mem.indexOf(u8, ps, try g.print(", {s}", .{have}))) |at| {
                    ps = try g.print("{s}, {s}{s}", .{ ps[0..at], want, ps[at + 2 + have.len ..] });
                    break;
                };
            };
            // The env and depth parameters, before `ev` in a handler table.
            for ([_][]const u8{ ", _boink_env, _boink_d", ", _boink_env, boink_d", ", boink_env, boink_d" }) |sfx| if (std.mem.indexOf(u8, ps, sfx)) |at| {
                ps = try g.print("{s}, {s}{s}", .{ ps[0..at], env, ps[at + sfx.len ..] });
                break;
            };
        }
        if (sig orelse try g.scopeSig(name, ps)) |s| try o.ln(g.a, 0, try g.print("{s} : {s}", .{ name, s }));
        try o.ln(g.a, 0, try g.print("{s} = |{s}|", .{ name, ps }));
        try o.ln(g.a, 1, "match boink_i {");
        try g.emitArms(o, arms, part);
        try o.ln(g.a, 2, try g.print("_ => crash \"boink: no {s} ${{boink_i.to_str()}} in {s}\"", .{ what, g.opts.file }));
        try o.ln(g.a, 1, "}");
    }

    /// The payload accessors (JF5, design D): the payload of a case, under a run-time guard on
    /// the case, so `_` is never a redundant pattern; a stale case crashes. After the tables,
    /// so Roc reports a wrong pattern in the key hole first.
    fn emitPays(g: *Gen, o: *Out) !void {
        const a = g.a;
        // The case tests of the act guards.
        for (g.has_used.items) |h| {
            const info = g.matches.items[h[0]];
            const name = try g.print("boink_has_{d}_{d}", .{ h[0], h[1] });
            try o.ln(a, 0, "");
            if (info.ty != null and !g.component) try o.ln(a, 0, try g.print("{s} : U64, {s} -> Bool", .{ name, info.ty.? }));
            try o.ln(a, 0, try g.print("{s} = |boink_c, boink_s|", .{name}));
            try g.payMatch(o, info);
            var arm: Buf = .{};
            try g.patternWith(&arm, info.m.cases[h[1]].pat, &.{});
            try arm.f(a, " if boink_c == {d} => Bool.True", .{h[1]});
            try o.lines(a, 2, arm);
            try o.ln(a, 2, "_ => Bool.False");
            try o.ln(a, 1, "}");
        }
        for (g.pays.items) |p| {
            if (!p.used and !p.used_over) continue;
            const info = g.matches.items[p.match];
            const cs = info.m.cases[p.case];
            const keep = [_]lex.Use{.{ .name = p.name, .start = 0, .path = &.{}, .effect = false }};
            const name = try g.print("boink_pay_{d}_{d}_{s}", .{ p.match, p.case, p.name });
            if (p.used) {
                try o.ln(a, 0, "");
                if (info.ty != null and !g.component) try o.ln(a, 0, try g.print("{s} : U64, {s} -> _", .{ name, info.ty.? }));
                try o.ln(a, 0, try g.print("{s} = |boink_c, boink_s|", .{name}));
                try g.payMatch(o, info);
                var arm: Buf = .{};
                try g.patternWith(&arm, cs.pat, &keep);
                try arm.f(a, " if boink_c == {d} => {s}", .{ p.case, p.name });
                try o.lines(a, 2, arm);
                try o.ln(a, 2, try g.print("_ => crash \"boink: stale case ({s})\"", .{try g.locStr(cs.at)}));
                try o.ln(a, 1, "}");
            }
            // In an act: the value at the act start when the case changed in the act.
            if (p.used_or) {
                try o.ln(a, 0, "");
                if (info.ty != null and !g.component) try o.ln(a, 0, try g.print("boink_pay_or_{d}_{d}_{s} : U64, {s}, {s} -> _", .{ p.match, p.case, p.name, info.ty.?, info.ty.? }));
                try o.ln(a, 0, try g.print("boink_pay_or_{d}_{d}_{s} = |boink_c, boink_s, boink_o|", .{ p.match, p.case, p.name }));
                try g.payMatch(o, info);
                var arm: Buf = .{};
                try g.patternWith(&arm, cs.pat, &keep);
                try arm.f(a, " if boink_c == {d} => {s}", .{ p.case, p.name });
                try o.lines(a, 2, arm);
                try o.ln(a, 2, try g.print("_ => {s}(boink_c, boink_o)", .{name}));
                try o.ln(a, 1, "}");
            }
            // The updater: a stale case leaves the value as it is.
            if (p.used_over) {
                try o.ln(a, 0, "");
                if (info.ty != null and !g.component) try o.ln(a, 0, try g.print("boink_payover_{d}_{d}_{s} : U64, {s}, (_ -> _) -> {s}", .{ p.match, p.case, p.name, info.ty.?, info.ty.? }));
                try o.ln(a, 0, try g.print("boink_payover_{d}_{d}_{s} = |boink_c, boink_s, boink_f|", .{ p.match, p.case, p.name }));
                try g.payMatch(o, info);
                const u = try g.updaterArm(cs, p.at, p.name);
                var arm: Buf = .{};
                try arm.buf(a, u.pat);
                try arm.f(a, " if boink_c == {d} => ", .{p.case});
                try arm.buf(a, u.expr);
                try o.lines(a, 2, arm);
                try o.ln(a, 2, "boink_o => boink_o");
                try o.ln(a, 1, "}");
            }
        }
    }

    /// `match boink_s {` of an accessor. `match` maps to the one of `{#match`: Roc's report on
    /// a pattern lands where the key hole's report on it does, and `dedupe` (main.zig) keeps one.
    fn payMatch(g: *Gen, o: *Out, info: MatchInfo) !void {
        var head: Buf = .{};
        try head.copy(g.a, g.src, info.m.open + 2, info.m.open + 7, true);
        try head.s(g.a, " boink_s {");
        try o.lines(g.a, 1, head);
    }

    pub fn emit(g: *Gen, root: VNode, scripts: []const parse.Script, infos: []const parse.ScriptInfo) !Output {
        const a = g.a;
        g.table = .none;
        var o: Out = .{};
        const hash = std.hash.Wyhash.hash(0, g.src);
        try o.ln(a, 0, try g.print("## Generated by boink from {s}. Do not edit: edit {s}.", .{ g.opts.file, g.sourceName() }));
        try o.ln(a, 0, try g.print("## boink {s}, source hash {x:0>16}", .{ version, hash }));
        var imports: std.ArrayList([]const u8) = .empty;
        try imports.appendSlice(a, &.{ "import core.View", "import core.Attr" });
        for (infos) |inf| for (inf.imports) |im| {
            if (!inList(imports.items, im)) try imports.append(a, im);
        };
        if (g.awaits.items.len > 0) for ([_][]const u8{ "import core.Ctx", "import core.Io" }) |im| if (!inList(imports.items, im)) try imports.append(a, im);
        for (g.imports.items) |im| if (!inList(imports.items, im)) try imports.append(a, im);
        // The op list names `Ctx` and `Template`; the view lowering writes none (step DL).
        if (!g.viewLowering()) for ([_][]const u8{ "import core.Ctx", "import core.Template" }) |im| if (!inList(imports.items, im)) try imports.append(a, im);
        for (imports.items) |im| try o.ln(a, 0, im);
        var private: ?usize = null;
        var module: ?usize = null;
        for (scripts, 0..) |s, k| if (s.module) {
            module = k;
        } else {
            private = k;
        };
        if (private) |k| {
            const inf = infos[k];
            try o.ln(a, 0, "");
            try o.ln(a, 0, try g.print("# ---- <script lang=\"roc\">, {s} (verbatim) ----", .{try g.lineStr(inf.first_line)}));
            if (inf.copy.end > inf.copy.start) try g.emitCopy(&o, inf.copy, 0);
        }
        try o.ln(a, 0, "");
        try o.ln(a, 0, "# ---- module ----");
        try o.ln(a, 0, try g.print("{s} :: [].{{", .{g.opts.module}));
        if (private) |k| {
            for (infos[k].aliases) |al| try o.ln(a, 1, try g.print("{s} : {s}", .{ al.name, al.name }));
            if (infos[k].aliases.len > 0) try o.ln(a, 0, "");
        }
        if (module) |k| {
            const inf = infos[k];
            try o.ln(a, 1, try g.print("# ---- <script module lang=\"roc\">, {s} (verbatim, one tab in) ----", .{try g.lineStr(inf.first_line)}));
            if (inf.copy.end > inf.copy.start) try g.emitCopy(&o, inf.copy, 1);
            try o.ln(a, 0, "");
        }
        if (g.component) {
            try o.ln(a, 1, "## The component: `step` is the env entries above its use; `props` holds a `Scope` for each bindable prop (`get` and `over` read and write its place in the root model, `modes` masks the write modes) and a function for each value prop.");
        } else try o.ln(a, 1, try g.print("view : View({s})", .{g.model}));
        try o.ln(a, 1, "view = boink_view");
        if (!g.viewLowering()) {
            try o.ln(a, 0, "");
            if (g.component) {
                try o.ln(a, 1, "## The view as template ops, for the op list of a parent (the release-ops platform flavor).");
            } else {
                try o.ln(a, 1, "## The view as template ops: the release-ops platform flavor uses it in place of `Template.lower(view)`.");
                try o.ln(a, 1, try g.print("ops : (Template.Block -> Ctx({s})), (Template.Block, View({s}) => {{}}) -> Template({s})", .{ g.model, g.model, g.model }));
            }
            try o.ln(a, 1, "ops = boink_template");
        }
        try o.ln(a, 0, "}");

        // Helpers.
        if (g.used_str or g.used_flag or g.used_join or g.used_range or g.used_list or g.used_static or g.used_orphans) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# ---- helpers (later: core.Gen) ----");
            var first = true;
            if (g.used_str) {
                try o.ln(a, 0, "boink_str : a -> Str where [a.to_str : a -> Str]");
                try o.ln(a, 0, "boink_str = |boink_v| boink_v.to_str()");
                first = false;
            }
            if (g.used_flag) {
                if (!first) try o.ln(a, 0, "");
                try o.ln(a, 0, "boink_flag : Bool -> Str");
                try o.ln(a, 0, "boink_flag = |boink_b| if (boink_b) \"1\" else \"\"");
                first = false;
            }
            if (g.used_join) {
                if (!first) try o.ln(a, 0, "");
                try o.ln(a, 0, "boink_join : List(Str) -> Str");
                try o.ln(a, 0, "boink_join = |boink_parts| Str.join_with(boink_parts.keep_if(|boink_p| !boink_p.is_empty()), \" \")");
                first = false;
            }
            if (g.used_orphans) {
                if (!first) try o.ln(a, 0, "");
                try o.ln(a, 0, "# The check note of a form (FM14, in the view only): its issues that no key of a bind leads to,");
                try o.ln(a, 0, "# one line each. A key has `*` for the key of a row; a path above a key or under it is covered.");
                try o.ln(a, 0, "boink_orphans : Form(i, c), Str, List(Str) -> Str where [i.check : i -> Form.Report(_o, c)]");
                try o.ln(a, 0, "boink_orphans = |boink_f, boink_name, boink_pats| {");
                try o.ln(a, 1, "boink_own = match boink_f.draft.check().output {");
                try o.ln(a, 2, "Ok(_) => []");
                try o.ln(a, 2, "Err(boink_is) => boink_is");
                try o.ln(a, 1, "}");
                try o.ln(a, 1, "boink_lines = boink_own.concat(boink_f.found).map(|boink_x| boink_x.path).keep_if(|boink_p| !boink_pats.any(|boink_pat| boink_near(boink_p, boink_pat))).map(|boink_p| \"boink: ${boink_name} has an issue at \\\"${boink_p}\\\" and no field there\")");
                try o.ln(a, 1, "Str.join_with(boink_lines, \"\\n\")");
                try o.ln(a, 0, "}");
                try o.ln(a, 0, "");
                try o.ln(a, 0, "boink_near : Str, Str -> Bool");
                try o.ln(a, 0, "boink_near = |boink_path, boink_key| {");
                try o.ln(a, 1, "boink_ps = boink_path.split_on(\".\")");
                try o.ln(a, 1, "boink_ks = boink_key.split_on(\".\")");
                try o.ln(a, 1, "boink_n = if (boink_ps.len() < boink_ks.len()) boink_ps.len() else boink_ks.len()");
                try o.ln(a, 1, "boink_ps.take_first(boink_n).map_with_index(|boink_s, boink_i| boink_s == (boink_ks.get(boink_i) ?? \"\") or boink_ks.get(boink_i) == Ok(\"*\")).all(|boink_x| boink_x)");
                try o.ln(a, 0, "}");
                first = false;
            }
            if (g.used_range) {
                if (!first) try o.ln(a, 0, "");
                try o.ln(a, 0, "# The items of a keys call: all, or the range the host asks for after the env");
                try o.ln(a, 0, "# entries of the each, a start and a count (a drop self reads the writer's key).");
                try o.ln(a, 0, "boink_range : List(a), List(U64), U64 -> List(a)");
                try o.ln(a, 0, "boink_range = |boink_xs, boink_env, boink_at|");
                try o.ln(a, 1, "match (boink_env.get(boink_at), boink_env.get(boink_at + 1)) {");
                try o.ln(a, 2, "(Ok(boink_from), Ok(boink_count)) => boink_xs.sublist({ start: boink_from, len: boink_count })");
                try o.ln(a, 2, "_ => boink_xs");
                try o.ln(a, 1, "}");
                first = false;
            }
            if (g.used_static) {
                if (!first) try o.ln(a, 0, "");
                try o.ln(a, 0, "# The op of a static directive (`in:css`): the call gives a `Static`, as in `Template.lower`.");
                try o.ln(a, 0, "boink_static_spec : Attr(s) -> { c : U8, n : U32, a : Str, b : Str, i : U64, j : U64 }");
                try o.ln(a, 0, "boink_static_spec = |boink_a|");
                try o.ln(a, 1, "match boink_a {");
                try o.ln(a, 2, "Static(boink_n, boink_v) => { c: 10, n: 0, a: boink_n, b: boink_v, i: 0, j: 0 }");
                try o.ln(a, 2, try g.print("_ => crash \"boink: a static directive gave no Static attribute in {s}\"", .{g.opts.file}));
                try o.ln(a, 1, "}");
                first = false;
            }
            if (g.used_list) {
                if (!first) try o.ln(a, 0, "");
                try o.ln(a, 0, "# The list of an edit whose bounds were checked first (`swap`, `insert`, `update`,");
                try o.ln(a, 0, "# `set`): no `?? xs`, which would keep the old list alive and make the edit copy it.");
                try o.ln(a, 0, "boink_edited : Try(List(a), [OutOfBounds]) -> List(a)");
                try o.ln(a, 0, "boink_edited = |boink_r|");
                try o.ln(a, 1, "match boink_r {");
                try o.ln(a, 2, "Ok(boink_l) => boink_l");
                try o.ln(a, 2, "Err(_) => []");
                try o.ln(a, 1, "}");
            }
        }

        // Each accessors. The selection helpers use the item accessor; a
        // nested accessor uses the outer one.
        for (g.eaches.items) |*info| {
            if (info.used_sel or info.used_select or info.used_zoom) info.used_item = true;
            if (info.used_zoom) info.used_over = true;
        }
        var k: usize = g.eaches.items.len;
        while (k > 0) {
            k -= 1;
            const info = g.eaches.items[k];
            if (info.src.root == .item and (info.used_item or info.used_over or info.used_drop)) {
                const j = info.src.root.item;
                if (info.used_item) g.eaches.items[j].used_item = true;
                if (info.used_over or info.used_drop) g.eaches.items[j].used_over = true;
            }
            if (info.used_select) if (info.sel) |sel| if (sel.root == .item) {
                g.eaches.items[sel.root.item].used_over = true;
            };
            // IT1: the accessor of an iterated each reads the items its source names.
            if (info.iter != null and info.used_item) g.markBoundItems(info.iter_b);
        }
        for (g.eaches.items, 0..) |info, id| {
            if (!(info.used_item or info.used_over or info.used_drop)) continue;
            // In content for a dynamic slot (C4) the accessors take `boink_cn`; an annotation
            // leaves its type to Roc (`_`).
            const ecn = g.eachCn(@intCast(id));
            const sa = if (ecn) (if (g.component) "boink_step, boink_props, boink_cn, " else "boink_cn, ") else if (g.component) "boink_step, boink_props, " else "";
            // The item accessor of an each over a slot argument takes no scope (`itemSa`).
            const loc = try g.locStr(info.node.open);
            const crash_ = try g.print("crash \"boink: stale each index ({s})\"", .{loc});
            const idx = try g.eachIdx(@intCast(id));
            try o.ln(a, 0, "");
            try o.ln(a, 0, try g.print("# ---- {s}, {s}, depth {d} ----", .{ try g.tagText(info.node), loc, info.depth }));
            var sep = false;
            if (info.used_item) if (info.iter != null) {
                // IT1: the list is made from the source each time: the names it reads, then
                // `List.from_iter((SRC).iter()).get(index)`.
                const tail = try g.print(".get({s}) ?? {s}", .{ idx, crash_ });
                const body = try g.iterExpr(@intCast(id), tail);
                // The model's type is known; the item's is the source's, which Roc finds.
                if (!g.component and !ecn) try o.ln(a, 0, try g.print("boink_item_{d} : {s}, List(U64), U64 -> _", .{ id, g.model }));
                var hb: Buf = .{};
                try hb.f(g.a, "boink_item_{d} = |{s}boink_m, boink_env, boink_d| ", .{ id, try g.accHead(body.text.items, ecn) });
                try hb.buf(g.a, body);
                try o.lines(a, 0, hb);
                sep = true;
            } else if (g.eachPart(@intCast(id))) |p| {
                // An each over a part value (AW6.4): the item is read from the value by its env index.
                // `List.get`, not the method: the value's type is known only where the part is used.
                const body = try g.print("List.get({s}, {s}) ?? {s}", .{ try g.listExpr(@intCast(id), "boink_m"), idx, crash_ });
                try o.ln(a, 0, try g.print("boink_item_{d} = |{s}boink_v{d}, boink_env, boink_d| {s}", .{ id, if (g.placeArg(info.src)) "boink_cn, " else try g.accHead(body, ecn), p, body }));
                sep = true;
            } else {
                if (info.item_type != null and !g.component and !ecn) try o.ln(a, 0, try g.print("boink_item_{d} : {s}, List(U64), U64 -> {s}", .{ id, g.model, info.item_type.? }));
                const body = try g.print("{s}.get({s}) ?? {s}", .{ try g.listExpr(@intCast(id), "boink_m"), idx, crash_ });
                try o.ln(a, 0, try g.print("boink_item_{d} = |{s}boink_m, boink_env, boink_d| {s}", .{ id, if (g.placeArg(info.src)) "boink_cn, " else try g.accHead(body, ecn), body }));
                sep = true;
            };
            if (info.used_over) {
                if (sep) try o.ln(a, 0, "");
                if (info.item_type != null and !g.component and !ecn) try o.ln(a, 0, try g.print("boink_over_{d} : {s}, List(U64), U64, ({s} -> {s}) -> {s}", .{ id, g.model, info.item_type.?, info.item_type.?, g.model }));
                const upd = try g.print(".update({s}, boink_f) ?? {s}", .{ idx, crash_ });
                const body = try g.listWrite(info, upd);
                try o.ln(a, 0, try g.print("boink_over_{d} = |{s}boink_m, boink_env, boink_d, boink_f| {s}", .{ id, try g.accHead(body, ecn), body }));
                sep = true;
            }
            if (info.used_drop) {
                if (sep) try o.ln(a, 0, "");
                if (!g.component and !ecn) try o.ln(a, 0, try g.print("boink_drop_{d} : {s}, List(U64), U64 -> {s}", .{ id, g.model, g.model }));
                const upd = try g.print(".drop_at({s})", .{idx});
                const body = try g.listWrite(info, upd);
                try o.ln(a, 0, try g.print("boink_drop_{d} = |{s}boink_m, boink_env, boink_d| {s}", .{ id, try g.accHead(body, ecn), body }));
                sep = true;
            }
            if (info.used_sel or info.used_select) {
                const kc = g.exprCode(info.node.key.?);
                const sel = info.sel.?;
                if (info.used_sel) {
                    if (sep) try o.ln(a, 0, "");
                    if (!g.component and !ecn) try o.ln(a, 0, try g.print("boink_sel_{d} : {s}, List(U64), U64 -> Bool", .{ id, g.model }));
                    try o.ln(a, 0, try g.print("boink_sel_{d} = |{s}boink_m, boink_env, boink_d| {{", .{ id, sa }));
                    try o.ln(a, 1, try g.print("{s} = boink_item_{d}({s}boink_m, boink_env, boink_d)", .{ info.item_name, id, if (g.placeArg(info.src)) "boink_cn, " else sa }));
                    var b = try g.wrapped("boink_str", kc);
                    try b.f(a, " == {s}", .{try g.readPlace(sel, "boink_m")});
                    try o.lines(a, 1, b);
                    try o.ln(a, 0, "}");
                    sep = true;
                }
                if (info.used_select) {
                    sep = true;
                    try o.ln(a, 0, "");
                    if (!g.component and !ecn) try o.ln(a, 0, try g.print("boink_select_{d} : {s}, List(U64), U64 -> {s}", .{ id, g.model, g.model }));
                    try o.ln(a, 0, try g.print("boink_select_{d} = |{s}boink_m, boink_env, boink_d| {{", .{ id, sa }));
                    try o.ln(a, 1, try g.print("{s} = boink_item_{d}({s}boink_m, boink_env, boink_d)", .{ info.item_name, id, if (g.placeArg(info.src)) "boink_cn, " else sa }));
                    try o.lines(a, 1, try g.writePlace("boink_m", sel, try g.wrapped("boink_str", kc), false));
                    try o.ln(a, 0, "}");
                }
            }
            if (info.used_zoom) {
                // The zoom of `Ctx.zoom`: replies and task writes of a `Ctx`
                // handler in the item go to the item, found with the env at reply time.
                try o.ln(a, 0, "");
                if (info.item_type) |t| try o.ln(a, 0, try g.print("boink_zoom_{d} : Ctx.Zoom({s}, {s})", .{ id, g.model, t }));
                try o.ln(a, 0, try g.print("boink_zoom_{d} = {{", .{id}));
                try o.ln(a, 1, try g.print("get: boink_item_{d},", .{id}));
                try o.ln(a, 1, try g.print("over: boink_over_{d},", .{id}));
                try o.ln(a, 1, try g.print("take!: |boink_s, boink_env, boink_d, boink_k!| boink_k!(boink_s, boink_item_{d}(boink_s, boink_env, boink_d)),", .{id}));
                try o.ln(a, 1, try g.print("put: |boink_s, boink_env, boink_d, boink_a| boink_over_{d}(boink_s, boink_env, boink_d, |_| boink_a),", .{id}));
                try o.ln(a, 1, "step: 0,");
                try o.ln(a, 1, "list: Err(Pass),");
                try o.ln(a, 1, "drop: Err(Pass),");
                try o.ln(a, 1, "select: Err(Pass),");
                try o.ln(a, 1, "drop_self: Bool.False,");
                try o.ln(a, 0, "}");
            }
        }

        if (g.over_fields.items.len > 0) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# ---- root field writes that read the old value ----");
            for (g.over_fields.items, 0..) |fname, i| {
                if (i > 0) try o.ln(a, 0, "");
                if (g.fieldType(fname)) |t| try o.ln(a, 0, try g.print("boink_over_{s} : {s}, ({s} -> {s}) -> {s}", .{ fname, g.model, t, t, g.model }));
                try o.ln(a, 0, try g.print("boink_over_{s} = |boink_m, boink_f| {{ ..boink_m, {s}: boink_f(boink_m.{s}) }}", .{ fname, fname, fname }));
            }
        }

        if (g.map_fields.items.len > 0) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# ---- reporting maps (PF3): the field table entries in which two items differ ----");
            for (g.map_fields.items, 0..) |fname, i| {
                if (i > 0) try o.ln(a, 0, "");
                try g.emitSame(&o, fname);
            }
        }

        if (g.at_helpers.items.len > 0) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# ---- the writers of `ctx.at` (docs/BOINK_TASK_WRITES.md 3.2): the task gets `Io.effects` and its writers ----");
            for (g.at_helpers.items, 0..) |h, i| {
                if (i > 0) try o.ln(a, 0, "");
                try o.ln(a, 0, h.comment);
                try o.lines(a, 0, h.text);
            }
        }

        if (g.helpers.items.len > 0) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# ---- components ----");
            for (g.helpers.items, 0..) |h, i| {
                if (i > 0) try o.ln(a, 0, "");
                try o.ln(a, 0, h.comment);
                try o.lines(a, 0, h.text);
            }
        }

        // C4: `boink_cn`'s type is left to Roc (`_`).
        const cs: []const u8 = if (g.cn) "_, " else "";
        const sig_t: ?[]const u8 = if (g.component) null else try g.print("U64, {s}{s}, List(U64), U64 -> Str", .{ cs, g.model });
        const sig_k: ?[]const u8 = if (g.component) null else try g.print("U64, {s}{s}, List(U64), U64 -> List(Str)", .{ cs, g.model });
        if (mainArms(g.texts.items) > 0 or mainArms(g.keys.items) > 0) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# ---- holes ----");
        }
        if (mainArms(g.texts.items) > 0) try g.table_(&o, "boink_texts", sig_t, try g.params(.texts), g.texts.items, "text hole");
        if (mainArms(g.keys.items) > 0) {
            if (mainArms(g.texts.items) > 0) try o.ln(a, 0, "");
            try g.table_(&o, "boink_keys", sig_k, try g.params(.keys), g.keys.items, "keys hole");
        }
        // With a pure act that reports arms, every pure act returns its arm mask too (0: no arm).
        if (g.acts_mask) for (g.acts.items) |*arm| if (!arm.pair) {
            var r: Buf = .{};
            try r.s(a, "(");
            try r.buf(a, arm.result);
            try r.s(a, if (arm.mask) ", " ++ avar ++ ")" else ", 0)");
            arm.result = r;
        };
        if (mainArms(g.acts.items) > 0) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# ---- handlers ----");
            const ret = if (g.acts_mask) try g.print("({s}, U64)", .{g.model}) else g.model;
            const sig: ?[]const u8 = if (g.component) null else try g.print("U64, {s}{s}, List(U64), U64, Str -> {s}", .{ cs, g.model, ret });
            const ps = try g.print("{s}, {s}", .{ try g.params(.acts), if (g.uses_ev[@backingInt(Table.acts)]) "boink_ev" else "_boink_ev" });
            try g.table_(&o, "boink_acts", sig, ps, g.acts.items, "handler");
        }
        if (mainArms(g.acts_with.items) > 0) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# ---- handlers with a Ctx ----");
            const sig: ?[]const u8 = if (g.component) null else try g.print("U64, {s}{s}, List(U64), U64, Str, Ctx({s}) => {s}", .{ cs, g.model, g.model, g.model });
            const ps = try g.print("{s}, {s}, {s}", .{ try g.params(.acts_with), if (g.uses_ev[@backingInt(Table.acts_with)]) "boink_ev" else "_boink_ev", if (g.uses_ctx) "boink_ctx" else "_boink_ctx" });
            try g.table_(&o, "boink_acts_with!", sig, ps, g.acts_with.items, "handler");
        }
        if (g.problems.items.len > 0) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# ---- the onproblem handlers of <boink:persist> ----");
            var reads = false;
            for (g.problems.items) |arm| {
                for (arm.lines) |l| reads = reads or usesWord(l.text.items, "boink_ev");
            }
            const sig = try g.print("U64, {s}, Stored.Problem -> {s}", .{ g.model, g.model });
            try g.table_(&o, "boink_problems", sig, if (reads) "boink_i, boink_m, boink_ev" else "boink_i, boink_m, _boink_ev", g.problems.items, "onproblem handler");
        }

        if (g.awaits.items.len > 0) try g.emitAwaits(&o);

        // The tree first: it says if the view has a label scope (`used_scope`).
        var tb: Buf = .{};
        try g.emitTree(&tb, root);

        try o.ln(a, 0, "");
        try o.ln(a, 0, "# ---- tree ----");
        // C4: the wrappers take `boink_cn` (its type left to Roc in an annotation).
        const cnp: []const u8 = if (g.cn) "boink_cn, " else "";
        if (g.component) {
            if (mainArms(g.texts.items) > 0) {
                try o.ln(a, 0, try g.print("boink_t = |boink_step, boink_props, {s}boink_i| |boink_m, boink_env, boink_d| boink_texts(boink_i, boink_step, boink_props, {s}boink_m, boink_env, boink_d)", .{ cnp, cnp }));
                try o.ln(a, 0, "");
            }
            if (mainArms(g.keys.items) > 0) {
                try o.ln(a, 0, try g.print("boink_k = |boink_step, boink_props, {s}boink_i| |boink_m, boink_env, boink_d| boink_keys(boink_i, boink_step, boink_props, {s}boink_m, boink_env, boink_d)", .{ cnp, cnp }));
                try o.ln(a, 0, "");
            }
            if (mainArms(g.acts.items) > 0) {
                try o.ln(a, 0, try g.print("boink_on = |boink_step, boink_props, {s}boink_event, boink_mode, boink_i| On(boink_event, boink_mode, Pure(|boink_m, boink_env, boink_d, boink_ev| boink_acts(boink_i, boink_step, boink_props, {s}boink_m, boink_env, boink_d, boink_ev)))", .{ cnp, cnp }));
                try o.ln(a, 0, "");
            }
            // RT2: a route file's handlers with the root's `Ctx`.
            if (mainArms(g.acts_with.items) > 0) {
                try o.ln(a, 0, try g.print("boink_on_with = |boink_step, boink_props, {s}boink_event, boink_mode, boink_i| On(boink_event, boink_mode, With(|boink_m, boink_env, boink_d, boink_ev, boink_ctx| boink_acts_with!(boink_i, boink_step, boink_props, {s}boink_m, boink_env, boink_d, boink_ev, boink_ctx)))", .{ cnp, cnp }));
                try o.ln(a, 0, "");
            }
            if (g.used_scope) {
                try o.ln(a, 0, "# A label scope (AW14b): relative labels, which the engine joins to the use's write");
                try o.ln(a, 0, "# base; `/@part` for a node that reads only part values.");
                try o.ln(a, 0, "boink_scope = |boink_l, boink_v| Keyed(\"\\u(1)${boink_l}\", boink_v)");
                try o.ln(a, 0, "");
            }
            // A static component (a markdown page with no `Binds` fields, PL2) reads neither:
            // `_` names keep roc from warning about unused variables.
            const step_p: []const u8 = if (usesWord(tb.text.items, "boink_step")) "boink_step" else "_boink_step";
            const props_p: []const u8 = if (usesWord(tb.text.items, "boink_props")) "boink_props" else "_boink_props";
            try o.ln(a, 0, try g.print("boink_view = |{s}, {s}{s}|", .{ step_p, props_p, if (g.own_slots.len > 0) ", boink_sl" else "" }));
        } else {
            if (mainArms(g.texts.items) > 0) {
                try o.ln(a, 0, try g.print("boink_t : {s}U64 -> ({s}, List(U64), U64 -> Str)", .{ cs, g.model }));
                try o.ln(a, 0, try g.print("boink_t = |{s}boink_i| |boink_m, boink_env, boink_d| boink_texts(boink_i, {s}boink_m, boink_env, boink_d)", .{ cnp, cnp }));
                try o.ln(a, 0, "");
            }
            if (mainArms(g.keys.items) > 0) {
                try o.ln(a, 0, try g.print("boink_k : {s}U64 -> ({s}, List(U64), U64 -> List(Str))", .{ cs, g.model }));
                try o.ln(a, 0, try g.print("boink_k = |{s}boink_i| |boink_m, boink_env, boink_d| boink_keys(boink_i, {s}boink_m, boink_env, boink_d)", .{ cnp, cnp }));
                try o.ln(a, 0, "");
            }
            if (mainArms(g.acts.items) > 0) {
                // The view's handler drops the arm mask: only the op list carries arm sets.
                try o.ln(a, 0, try g.print("boink_on : {s}Str, U16, U64 -> Attr({s})", .{ cs, g.model }));
                try o.ln(a, 0, try g.print("boink_on = |{s}boink_event, boink_mode, boink_i| On(boink_event, boink_mode, Pure(|boink_m, boink_env, boink_d, boink_ev| boink_acts(boink_i, {s}boink_m, boink_env, boink_d, boink_ev){s}))", .{ cnp, cnp, if (g.acts_mask) ".0" else "" }));
                try o.ln(a, 0, "");
            }
            if (mainArms(g.acts_with.items) > 0) {
                try o.ln(a, 0, try g.print("boink_on_with : {s}Str, U16, U64 -> Attr({s})", .{ cs, g.model }));
                try o.ln(a, 0, try g.print("boink_on_with = |{s}boink_event, boink_mode, boink_i| On(boink_event, boink_mode, With(|boink_m, boink_env, boink_d, boink_ev, boink_ctx| boink_acts_with!(boink_i, {s}boink_m, boink_env, boink_d, boink_ev, boink_ctx)))", .{ cnp, cnp }));
                try o.ln(a, 0, "");
            }
            if (g.used_scope) {
                try o.ln(a, 0, "# A label scope (docs/BOINK_WRITES.md 3.1, as `Lift.scope`): absolute labels, so a scope");
                try o.ln(a, 0, "# in another does not join; `=` alone is the stored mark of the each after it (W5).");
                try o.ln(a, 0, try g.print("boink_scope : Str, View({s}) -> View({s})", .{ g.model, g.model }));
                try o.ln(a, 0, "boink_scope = |boink_l, boink_v| Keyed(\"\\u(1)${boink_l}\", boink_v)");
                try o.ln(a, 0, "");
            }
            try o.ln(a, 0, try g.print("boink_view : View({s})", .{g.model}));
            try o.ln(a, 0, "boink_view =");
        }
        try g.treeLines(&o, tb);
        if (g.cn) try g.emitCn0(&o);

        // The view lowering (DVUI, D7) lowers `view` at run time: no op list.
        if (!g.viewLowering()) try g.emitOps(&o, root);
        try g.emitPays(&o);

        // Line map: generated line and column, source line and column, length.
        var m: std.ArrayList(u8) = .empty;
        // Through the upstream map (PL1): the runs in the plugin's source.
        try m.print(a, "{s}{s}\n# boink map v2: {s}.roc (generated line col, source line col, length)\n", .{ srcmap.source_prefix, g.sourceName(), g.opts.module });
        for (o.map.items) |e| {
            const lc = diagm.lineCol(g.src, e.src);
            const r: srcmap.Run = .{ .out_line = e.gen_line, .out_col = e.gen_col, .src_line = lc.line, .src_col = lc.col, .len = e.len };
            const runs = if (g.opts.upstream) |up| try srcmap.through(a, up.*, r) else &.{r};
            for (runs) |x| try m.print(a, "{d} {d} {d} {d} {d}\n", .{ x.out_line, x.out_col, x.src_line, x.src_col, x.len });
        }
        return .{ .roc = o.text.items, .map = m.items, .explain = if (g.opts.explain == .none) "" else try g.explainReport() };
    }

    // ---- P8: the op list (5.10) ----
    //
    // The ops as constant lists of plain records (`boink_spec_K`) and one loop
    // (`boink_list`) that adds the boxed hole and handler functions by index.
    // Measured (5.10): ops built one by one in code cost about 250 bytes each
    // (a record and four stub boxes); one string decoded at run time pulls in
    // `Str.split_on` and costs more than it saves. Each table (`boink_texts`,
    // `boink_keys`, `boink_acts`) has one call site, in `boink_tb`, `boink_kb`, `boink_ab`:
    // with three call sites LLVM inlined the whole match three times.

    /// A branch table of a `Switch` op: its lists by key, or a task node under its key.
    const BranchT = union(enum) {
        keyed: u32, // spec list id, for any key (`{#key}`)
        arms: []const u32, // spec list ids for keys "0", "1", ...
        task: struct { name_lit: []const u8, act: u32, n: u64, title: bool = false }, // `<boink:effect key>`, `<boink:title>`
    };

    /// A new spec list; its id is taken before its branches', so the root list is 0.
    fn specList(g: *Gen, nodes: []const VNode) E!u32 {
        const id: u32 = @intCast(g.spec_lists.items.len);
        try g.spec_lists.append(g.a, &.{});
        // A branch list is folded by `boink_list`, not by a content fold.
        const saved = g.cur_fold;
        g.cur_fold = null;
        defer g.cur_fold = saved;
        var out: std.ArrayList([]const u8) = .empty;
        for (nodes) |n| try g.specOf(&out, n);
        g.spec_lists.items[id] = out.items;
        return id;
    }

    /// The op spec of a static directive: `boink_static_spec(call)`, the op `Template.lower`
    /// makes of the `Static` the call gives. Its text keeps the runs of the call
    /// (`spec_bufs`), so roc's errors in it map to the template too.
    fn staticSpec(g: *Gen, cb: Buf) ![]const u8 {
        var b: Buf = .{};
        try b.s(g.a, "boink_static_spec(");
        try b.buf(g.a, cb);
        try b.s(g.a, ")");
        try g.spec_bufs.append(g.a, b);
        return b.text.items;
    }

    /// The spec list of the content of a component use (JF7), folded by content fold `fold`.
    /// Before each root the marks that give its names the meaning they have at the use: in an
    /// app the label scope `/`, no write base and the label table; in a component (C3) the
    /// slot mark of this module (the frame of its use's base) and the table. A forwarded slot
    /// has no marks: its roots have their own.
    fn contentList(g: *Gen, roots: []const VNode, fold: u32) E!u32 {
        const id: u32 = @intCast(g.spec_lists.items.len);
        try g.spec_lists.append(g.a, &.{});
        while (g.folds.items.len <= fold) try g.folds.append(g.a, .{});
        const saved = g.cur_fold;
        g.cur_fold = fold;
        defer g.cur_fold = saved;
        var out: std.ArrayList([]const u8) = .empty;
        for (roots) |r| {
            if (r != .slot) {
                if (g.component) {
                    try out.append(g.a, try g.spec(7, 0, try g.print("\"\\u(3){s}\"", .{g.opts.module}), "\"\"", 0, 0));
                } else {
                    try out.append(g.a, try g.spec(7, 1, "\"/\"", "\"\"", 0, 0));
                    try out.append(g.a, try g.spec(7, 0, "\"\\u(2)/\"", "\"\"", 0, 0));
                }
                if (g.hasTable()) try out.append(g.a, table_spec);
            }
            try g.specOf(&out, r);
        }
        g.spec_lists.items[id] = out.items;
        try g.content_lists.append(g.a, id);
        return id;
    }

    /// The root count of a content: its roots, a forwarded slot's (or its fallback's) in place
    /// of the slot (C3).
    fn contentCount(g: *Gen, roots: []const VNode) E![]const u8 {
        var b: std.ArrayList(u8) = .empty;
        var fixed: usize = 0;
        for (roots) |r| if (r != .slot) {
            fixed += 1;
        };
        if (fixed > 0 or fixed == roots.len) try b.print(g.a, "{d}.U32", .{fixed});
        for (roots) |r| if (r == .slot) {
            if (b.items.len > 0) try b.appendSlice(g.a, " + ");
            const name = g.own_slots[r.slot.idx].name;
            if (r.slot.fallback) |f| try b.print(g.a, "(if (boink_sl.{s}.n == 0) {d}.U32 else boink_sl.{s}.n)", .{ name, f.len, name }) else try b.print(g.a, "boink_sl.{s}.n", .{name});
        };
        return b.items;
    }

    /// The arguments of a content fold before its spec list: a component's scope and props,
    /// and its slot record when it has slots (C3).
    fn foldArgs(g: *Gen, cn: []const u8) ![]const u8 {
        if (!g.component) return cn;
        return g.print("boink_step, boink_props, {s}{s}", .{ cn, if (g.own_slots.len > 0) "boink_sl, " else "" });
    }

    /// The op 7 with `n` 2 that gives the label table (docs/BOINK_WRITES.md 3.1).
    const table_spec = "{ c: 7, n: 2, a: boink_labels, b: \"\", i: 0, j: 0 }";

    /// The op lists have a label table: the module names paths. A component's table names
    /// relative paths of its state (AW14b); one with no hole of the op list that names a
    /// path has none.
    fn hasTable(g: *const Gen) bool {
        return g.paths.items.len > 0 and (!g.component or g.opMasks());
    }

    /// One op spec: a plain record. `a` and `b` are Roc string literals.
    fn spec(g: *Gen, c: u32, n: u64, a: []const u8, b: []const u8, i: u64, j: u64) ![]const u8 {
        return g.print("{{ c: {d}, n: {d}, a: {s}, b: {s}, i: {d}, j: {d} }}", .{ c, n, a, b, i, j });
    }

    /// The `n` of a subscription op: its handler's mode in bits 0 to 2, and when its write
    /// set fits in 28 bits, bit 3 and the set in bits 4 and up (E2; the host's `Sub`). In
    /// a component 0: its modes depend on the use site (`scope.modes`), its sets are all.
    fn subN(g: *Gen, h: HRef) u64 {
        if (g.component) return 0;
        const sets: u64 = if (h.deps >> 28 == 0) 8 | h.deps << 4 else 0;
        return h.mode | sets;
    }

    fn handlerSpec(g: *Gen, h: HRef, c: u32, a: []const u8, b: []const u8) ![]const u8 {
        if (h.with) g.op_cx = true;
        // `n`: 1 drop self, 2 window move, 4 prevent, 8 stop (JF4), 16 capture, 32 samples,
        // 64 lock (EV1); the mode bits above 7 over 8.
        const n = @as(u64, if (h.drop_self) 1 else 0) | @as(u64, if (h.window) 2 else 0) | @as(u64, if (h.prevent) 4 else 0) | @as(u64, if (h.stop) 8 else 0) | @as(u64, if (h.capture) 16 else 0) | @as(u64, if (h.samples) 32 else 0) | @as(u64, if (h.lock) 64 else 0);
        return g.spec(c, n, a, b, h.idx, if (h.with) 1 else 0);
    }

    /// The `b` of a hole or handler op: its read or write sets as decimal numbers split
    /// by a space (5.11). "" when one of them is unknown: the host takes all fields.
    /// "" too when the op lists have no label table (`hasTable`: a module that names no
    /// path, a component whose holes read only all or nothing): a mask there would have
    /// no table around it, which the engine reads as all and reports in DEBUG (EM1), and
    /// "" says the same set (the scope) in the form the engine promises to take (MR2).
    fn setsLit(g: *Gen, sets: []const u64) ![]const u8 {
        if (!g.hasTable()) return "\"\"";
        for (sets) |x| if (x == ALL_FIELDS) return "\"\"";
        var b: std.ArrayList(u8) = .empty;
        try b.append(g.a, '"');
        for (sets, 0..) |x, k| {
            if (k > 0) try b.append(g.a, ' ');
            try b.print(g.a, "{d}", .{x});
        }
        try b.append(g.a, '"');
        return b.items;
    }

    fn holeSets(g: *Gen, idx: u32) ![]const u8 {
        return g.setsLit(&.{g.texts.items[idx].deps});
    }

    fn isRowNode(n: VNode, row: []const u8) bool {
        return switch (n) {
            .el => |el| std.mem.eql(u8, el.tag, row),
            .each => |e| isRowNode(e.kid.*, row),
            .show => |x| isRowNode(x.kid.*, row),
            else => false,
        };
    }

    fn isBlankNode(n: VNode) bool {
        return switch (n) {
            .text => |t| std.mem.trim(u8, t[1 .. t.len - 1], " ").len == 0,
            .sub => true,
            else => false,
        };
    }

    /// The children of `el` as the schema's builder makes them: with a `rows` rule (HTML's
    /// `View.el`), the runs of rows of a `table` go in a `tbody`.
    fn builtKids(g: *Gen, el: anytype) ![]VNode {
        // FM14: a note is in the view only: the op list has no node for it.
        const kids = blk: {
            var any = false;
            for (el.kids) |k| any = any or k == .note;
            if (!any) break :blk el.kids;
            var keep: std.ArrayList(VNode) = .empty;
            for (el.kids) |k| if (k != .note) try keep.append(g.a, k);
            break :blk keep.items;
        };
        const rows = g.opts.schema.builder.rows orelse return kids;
        if (!std.mem.eql(u8, el.tag, rows.parent)) return kids;
        var out: std.ArrayList(VNode) = .empty;
        var run: std.ArrayList(VNode) = .empty;
        for (kids) |k| {
            if (isRowNode(k, rows.row) or (run.items.len > 0 and isBlankNode(k))) {
                try run.append(g.a, k);
            } else {
                if (run.items.len > 0) try out.append(g.a, .{ .el = .{ .tag = rows.group, .attrs = &.{}, .kids = try run.toOwnedSlice(g.a) } });
                try out.append(g.a, k);
            }
        }
        if (run.items.len > 0) try out.append(g.a, .{ .el = .{ .tag = rows.group, .attrs = &.{}, .kids = try run.toOwnedSlice(g.a) } });
        return out.toOwnedSlice(g.a);
    }

    /// The op specs of `n` in pre-order, as `Template.lower` makes the ops.
    /// Codes as `Template.Op`, and 100 a component's ops, 101 a plain view.
    fn specOf(g: *Gen, out: *std.ArrayList([]const u8), n: VNode) E!void {
        const e = "\"\"";
        switch (n) {
            .el => |el| {
                const kids = try g.builtKids(el);
                var slots: std.ArrayList(SlotKid) = .empty;
                for (kids) |k| if (k == .slot) try slots.append(g.a, .{ .idx = k.slot.idx, .fb = if (k.slot.fallback) |f| f.len else 0 });
                if (slots.items.len > 0) {
                    // Op 103 (JF7): its kid count adds the roots of its slots (`boink_sn`).
                    try g.slot_counts.append(g.a, slots.items);
                    if (g.cur_fold) |f| {
                        g.folds.items[f].count = true;
                    } else g.list_count = true;
                    try out.append(g.a, try g.spec(103, kids.len - slots.items.len, try g.print("\"{s}\"", .{el.tag}), e, g.slot_counts.items.len - 1, 0));
                } else try out.append(g.a, try g.spec(1, kids.len, try g.print("\"{s}\"", .{el.tag}), e, 0, 0));
                for (el.attrs) |at| try out.append(g.a, switch (at) {
                    .static => |x| try g.spec(10, 0, try g.print("\"{s}\"", .{x.name}), x.lit, 0, 0),
                    .hole => |x| try g.spec(x.kind, 0, try g.print("\"{s}\"", .{x.name}), try g.holeSets(x.idx), x.idx, 0),
                    .on => |h| if (try g.compEvent(h)) |ev| try g.handlerSpec(h, 20 + @as(u32, h.mode), try g.print("\"{s}\"", .{ev}), e) else try g.handlerSpec(h, 20 + @as(u32, h.mode), try g.print("\"{s}\"", .{h.event}), if (h.arms.len > 0) try g.print("\"{d} {s}\"", .{ h.deps, h.arms }) else try g.setsLit(&.{h.deps})),
                    .call => |b| try g.staticSpec(b),
                });
                for (kids) |k| try g.specOf(out, k);
            },
            .text => |t| try out.append(g.a, try g.spec(2, 0, t, e, 0, 0)),
            .text_of => |h| try out.append(g.a, try g.spec(3, 0, e, try g.holeSets(h), h, 0)),
            .show => |x| {
                try out.append(g.a, try g.spec(5, 0, e, try g.holeSets(x.hole), x.hole, 0));
                try g.specOf(out, x.kid.*);
            },
            .each => |ea| {
                const kd = g.keys.items[ea.keys].deps;
                // The index mark (IX1), then the stored mark: label scopes whose labels are `# ...` and `=` (W5).
                if (ea.ix.len > 0) try out.append(g.a, try g.spec(7, 1, try g.print("\"{s}\"", .{ea.ix}), e, 0, 0));
                if (ea.stored) try out.append(g.a, try g.spec(7, 1, try g.print("\"{s}\"", .{try g.storedLabels(ea.list)}), e, 0, 0));
                // A windowed each (MC4b): the window mark, and the edges hole as the each's text.
                if (ea.edges != null) try out.append(g.a, try g.spec(7, 1, "\"~\"", e, 0, 0));
                if (ea.by) |by| {
                    try out.append(g.a, try g.spec(9, by.kind, e, try g.setsLit(&.{ kd, g.texts.items[by.hole].deps }), ea.keys, ea.edges orelse by.hole));
                } else if (ea.edges) |ed| {
                    g.op_window = true;
                    try out.append(g.a, try g.spec(4, 1, e, try g.setsLit(&.{kd}), ea.keys, ed));
                } else try out.append(g.a, try g.spec(4, 0, e, try g.setsLit(&.{kd}), ea.keys, 0));
                try g.specOf(out, ea.kid.*);
            },
            .key => |k| {
                const id = try g.specList(&.{k.kid.*});
                try g.branch_tables.append(g.a, .{ .keyed = id });
                // `n` 1: the branch does not read the key, the host compiles it one time (E8).
                try out.append(g.a, try g.spec(6, 1, e, try g.holeSets(k.hole), k.hole, g.branch_tables.items.len - 1));
            },
            .switch_ => |sw| {
                var ids: std.ArrayList(u32) = .empty;
                for (sw.branches) |br| try ids.append(g.a, try g.specList(&.{br}));
                try g.branch_tables.append(g.a, .{ .arms = ids.items });
                try out.append(g.a, try g.spec(6, switchKind(sw), e, try g.holeSets(sw.hole), sw.hole, g.branch_tables.items.len - 1));
            },
            .sub => |x| if (x.key) |kh| {
                g.op_cx = true;
                try g.branch_tables.append(g.a, .{ .task = .{ .name_lit = x.arg, .act = x.on.idx, .n = g.subN(x.on), .title = std.mem.eql(u8, x.kind, "title") } });
                // The key hole's read set (X2): a write that misses it does not call it.
                try out.append(g.a, try g.spec(6, 0, e, try g.holeSets(kh), kh, g.branch_tables.items.len - 1));
            } else {
                if (x.on.with) g.op_cx = true;
                // A write set past bit 27 does not fit in `n`: a label scope of its paths
                // gives it (the op's `n` is then its mode alone, so its set is the scope's;
                // W3). A keyed task keeps the fallback (all): its key hole has a mask, which
                // a scope would make relative.
                const wide = !g.component and x.on.deps != ALL_FIELDS and x.on.deps >> 28 != 0;
                const labels = if (wide) try g.labelsOf(x.on.deps) else "";
                if (labels.len > 0) try out.append(g.a, try g.spec(7, 1, try g.strLit(labels), e, 0, 0));
                try out.append(g.a, try g.spec(8, if (labels.len > 0) x.on.mode else g.subN(x.on), try g.print("\"{s}\"", .{x.kind}), x.arg, x.on.idx, if (x.on.with) 1 else 0));
            },
            .slot => |sl| {
                // Op 102 (JF7): the slot's ops; `n` 1 with a fallback, its spec list in branch
                // table `j`. At the root of a block an empty text stands for no content.
                const empty = [_]VNode{.{ .text = "\"\"" }};
                const fb: ?[]const VNode = sl.fallback orelse if (sl.root) &empty else null;
                if (sl.site) |site| {
                    // Op 104 (C4): a render of a dynamic slot, `i` its site; its fallback is a
                    // spec list of its own.
                    if (g.cur_fold) |f| {
                        g.folds.items[f].dslot = true;
                    } else g.list_dslot = true;
                    if (fb) |f| g.slot_sites.items[site].fb_list = try g.specList(f);
                    try out.append(g.a, try g.spec(104, 0, e, e, site, 0));
                    return;
                }
                if (g.cur_fold) |f| {
                    g.folds.items[f].slot = true;
                } else g.list_slot = true;
                if (fb) |f| {
                    const id = try g.specList(f);
                    try g.branch_tables.append(g.a, .{ .keyed = id });
                    g.slot_fallbacks = true;
                    try out.append(g.a, try g.spec(102, 1, e, e, sl.idx, g.branch_tables.items.len - 1));
                } else try out.append(g.a, try g.spec(102, 0, e, e, sl.idx, 0));
            },
            .comp => |c| {
                g.op_cx = true;
                var text: Buf = c.ops;
                if (c.give) |give| {
                    // The slot record (JF7): the ops of each content, built here, and its root
                    // count. Its content fold is one deeper than the fold the use is in.
                    const fold: u32 = if (g.cur_fold) |f| f + 1 else 0;
                    var ob: Buf = .{};
                    try ob.buf(g.a, c.ops);
                    try ob.s(g.a, ", { ");
                    for (give, 0..) |gv, i| {
                        if (i > 0) try ob.s(g.a, ", ");
                        if (gv.roots) |roots| {
                            const id = try g.contentList(roots, fold);
                            if (gv.dyn) {
                                // A dynamic slot (C4): its ops are a function of the arguments
                                // and the env depth, which `boink_cn` carries into the content.
                                const cn = if (gv.arg) |ai| try g.print("{{ ..boink_cn, k: boink_dk, a{d}: boink_ar }}, ", .{ai}) else "{ ..boink_cn, k: boink_dk }, ";
                                try ob.f(g.a, "{s}: {{ ops: |{s}boink_ar, boink_dk| {s}({s}boink_spec_{d}, boink_cx, boink_st, boink_settle!), n: {s} }}", .{ gv.name, if (gv.arg == null) "_" else "", try foldName(g.a, "boink_kl", fold), try g.foldArgs(cn), id, try g.contentCount(roots) });
                            } else try ob.f(g.a, "{s}: {{ ops: {s}({s}boink_spec_{d}, boink_cx, boink_st, boink_settle!), n: {s} }}", .{ gv.name, try foldName(g.a, "boink_kl", fold), try g.foldArgs(if (g.cn) "boink_cn, " else ""), id, try g.contentCount(roots) });
                        } else if (gv.dyn) {
                            try ob.f(g.a, "{s}: {{ ops: |_boink_ar, _boink_dk| [], n: 0.U32 }}", .{gv.name});
                        } else try ob.f(g.a, "{s}: {{ ops: [], n: 0.U32 }}", .{gv.name});
                    }
                    try ob.s(g.a, " }, boink_cx, boink_st, boink_settle!)");
                    text = ob;
                }
                // A use in content (C3) is in the uses of its content fold (`boink_kc`).
                const list = if (g.cur_fold) |f| &g.folds.items[f].comps else &g.comp_ops;
                try list.append(g.a, text);
                // A label scope of its place (W3): its sets ("" in a component) are those labels.
                if (c.labels.len > 0) try out.append(g.a, try g.spec(7, 1, try g.strLit(c.labels), e, 0, 0));
                // Its write base (AW14 D2).
                if (c.base) |wb| try out.append(g.a, try g.spec(7, 0, try g.print("\"\\u(2){s}\"", .{wb}), e, 0, 0));
                try out.append(g.a, try g.spec(100, 0, e, e, list.items.len - 1, 0));
            },
            .await_ => |x| {
                // Op 17 (AW2): the key hole, the start box (`j`: the await), the pending part.
                g.op_cx = true;
                g.op_settle = true;
                const kh = g.awaits.items[x.id].key;
                try out.append(g.a, try g.spec(17, 0, e, try g.holeSets(kh), kh, x.id));
                try g.specOf(out, x.pending.*);
            },
            // FM14: a note is in the view only.
            .note => {},
            .raw => |b| {
                g.op_cx = true;
                try g.raw_ops.append(g.a, b.buf.text.items);
                if (b.labels.len > 0) try out.append(g.a, try g.spec(7, 1, try g.strLit(b.labels), e, 0, 0));
                try out.append(g.a, try g.spec(101, 0, e, e, g.raw_ops.items.len - 1, 0));
            },
        }
    }

    /// Content fold `f` (`boink_kl`, C3: `boink_kl1`, ...) and its uses (`boink_kc`, ...):
    /// the arms its spec lists need. A use in it calls the next fold, never this one.
    fn emitFold(g: *Gen, o: *Out, f: u32, fd: Fold, sp: []const u8, sx: []const u8, op_sl: []const u8) !void {
        const a = g.a;
        const slotted = g.component and g.own_slots.len > 0;
        const kl = try foldName(a, "boink_kl", f);
        const kc = try foldName(a, "boink_kc", f);
        const uses_sl = slotted and (fd.slot or fd.count or fd.dslot or op_sl.len > 0 or fd.comps.items.len > 0);
        const sl_p = if (!slotted) "" else if (uses_sl) "boink_sl, " else "_boink_sl, ";
        const op = try g.print("boink_op({s}{s}boink_o, boink_cx, boink_st{s})", .{ sp, op_sl, sx });
        try o.ln(a, 0, "");
        if (!fd.slot and !fd.count and !fd.dslot and fd.comps.items.len == 0) {
            try o.ln(a, 0, try g.print("{s} = |{s}{s}boink_spec, boink_cx, boink_st{s}| boink_spec.map(|boink_o| {s})", .{ kl, sp, sl_p, sx, op }));
        } else {
            var body: std.ArrayList(u8) = .empty;
            if (fd.dslot) try body.print(a, "if (boink_o.c == 104) boink_a.concat(boink_dslot({s}boink_sl, boink_o, boink_cx, boink_st{s})) else ", .{ sp, sx });
            if (fd.slot) {
                const slot_call = if (g.slot_fallbacks) try g.print("boink_slot({s}boink_sl, boink_o, boink_cx, boink_st{s})", .{ sp, sx }) else "boink_slot(boink_sl, boink_o)";
                try body.print(a, "if (boink_o.c == 102) boink_a.concat({s}) else ", .{slot_call});
            }
            if (fd.count) try body.print(a, "if (boink_o.c == 103) boink_a.append(boink_op({s}{s}{{ ..boink_o, c: 1, n: boink_o.n + boink_sn(boink_sl, boink_o.i) }}, boink_cx, boink_st{s})) else ", .{ sp, op_sl, sx });
            if (fd.comps.items.len > 0) try body.print(a, "if (boink_o.c == 100) boink_a.concat({s}({s}{s}boink_o.i, boink_cx, boink_st, boink_settle!)) else ", .{ kc, sp, if (slotted) "boink_sl, " else "" });
            try body.print(a, "boink_a.append({s})", .{op});
            try o.ln(a, 0, try g.print("{s} = |{s}{s}boink_spec, boink_cx, boink_st{s}|", .{ kl, sp, sl_p, sx }));
            try o.ln(a, 1, try g.print("boink_spec.fold([], |boink_a, boink_o| {s})", .{body.items}));
        }
        if (fd.comps.items.len == 0) return;
        // BG4: `_` for a parameter no use reads.
        var reads_step = false;
        var reads_props = false;
        var reads_sl = false;
        for (fd.comps.items) |c| {
            reads_step = reads_step or usesWord(c.text.items, "boink_step");
            reads_props = reads_props or usesWord(c.text.items, "boink_props");
            reads_sl = reads_sl or usesWord(c.text.items, "boink_sl");
        }
        var reads_cn = false;
        for (fd.comps.items) |c| reads_cn = reads_cn or usesWord(c.text.items, "boink_cn");
        const kc_cn: []const u8 = if (!g.cn) "" else if (reads_cn) "boink_cn, " else "_boink_cn, ";
        const kc_sp = if (g.component) try g.print("{s}boink_step, {s}boink_props, {s}", .{ if (reads_step) "" else "_", if (reads_props) "" else "_", kc_cn }) else kc_cn;
        const kc_sl = if (!slotted) "" else if (reads_sl) "boink_sl, " else "_boink_sl, ";
        try o.ln(a, 0, "");
        try o.ln(a, 0, try g.print("{s} = |{s}{s}boink_n, boink_cx, boink_st, boink_settle!|", .{ kc, kc_sp, kc_sl }));
        try o.ln(a, 1, "match boink_n {");
        for (fd.comps.items, 0..) |c, k| try o.lines(a, 2, try armBuf(a, k, c));
        try o.ln(a, 2, "_ => []");
        try o.ln(a, 1, "}");
    }

    /// `boink_slot`, the ops of slot `boink_o.i` (or of its fallback when the use gave none),
    /// and `boink_sn`, the root count of the slots among the kids of op 103 `boink_i` (JF7).
    fn emitSlotFns(g: *Gen, o: *Out, sp: []const u8, sx: []const u8) !void {
        const a = g.a;
        const one = g.own_slots.len == 1;
        if (g.slot_sites.items.len > 0) {
            // C4: the renders of dynamic slots (op 104): the slot's ops for the arguments and
            // the env depth there, or its fallback when the use gave no content.
            try o.ln(a, 0, "");
            var body: std.ArrayList(u8) = .empty;
            for (g.slot_sites.items, 0..) |st, k| {
                const name = g.own_slots[st.idx].name;
                const scall = try g.print("(boink_sl.{s}.ops)({s})", .{ name, try g.siteCall(@intCast(k)) });
                const arm = if (st.fb_list) |fl| try g.print("if (boink_sl.{s}.n == 0) boink_list({s}boink_sl, boink_spec_{d}, boink_cx, boink_st{s}) else {s}", .{ name, sp, fl, sx, scall }) else scall;
                if (k + 1 == g.slot_sites.items.len) try body.print(a, "\t\t_ => {s}\n", .{arm}) else try body.print(a, "\t\t{d} => {s}\n", .{ k, arm });
            }
            const many = g.slot_sites.items.len > 1;
            var reads: []const u8 = sp;
            for ([_][]const u8{ "boink_step", "boink_props", "boink_cn" }) |w| if (!usesWord(body.items, w)) {
                reads = try std.mem.replaceOwned(u8, a, reads, try g.print("{s}, ", .{w}), try g.print("_{s}, ", .{w}));
            };
            const fbs = blk: {
                for (g.slot_sites.items) |st| if (st.fb_list != null) break :blk true;
                break :blk false;
            };
            try o.ln(a, 0, try g.print("boink_dslot = |{s}boink_sl, {s}, {s}, {s}{s}|", .{ reads, if (many) "boink_o" else "_boink_o", if (fbs) "boink_cx" else "_boink_cx", if (fbs) "boink_st" else "_boink_st", if (sx.len > 0) (if (fbs) sx else ", _boink_settle!") else "" }));
            if (many) {
                try o.ln(a, 1, "match boink_o.i {");
                var it = std.mem.splitScalar(u8, body.items, '\n');
                while (it.next()) |l| if (l.len > 0) try o.ln(a, 0, l);
                try o.ln(a, 1, "}");
            } else {
                const l = std.mem.trimEnd(u8, body.items, "\n");
                try o.ln(a, 1, l["\t\t_ => ".len..]);
            }
        }
        // `boink_slot` for op 102; a module with no dynamic slot keeps it as before.
        var plain = g.list_slot or g.slot_sites.items.len == 0;
        for (g.folds.items) |fd| plain = plain or fd.slot;
        if (!plain) {} else if (g.slot_fallbacks) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, try g.print("boink_slot = |{s}boink_sl, boink_o, boink_cx, boink_st{s}| {{", .{ sp, sx }));
            try g.slotSelect(o, 1, "boink_s = ", "");
            try o.ln(a, 1, try g.print("if (boink_s.n == 0 and boink_o.n == 1) boink_list({s}boink_sl, boink_branch(boink_o.j, \"\"), boink_cx, boink_st{s}) else boink_s.ops", .{ sp, sx }));
            try o.ln(a, 0, "}");
        } else {
            try o.ln(a, 0, "");
            try o.ln(a, 0, try g.print("boink_slot = |boink_sl, {s}|", .{if (one) "_boink_o" else "boink_o"}));
            try g.slotSelect(o, 1, "", ".ops");
        }
        if (g.slot_counts.items.len == 0) return;
        try o.ln(a, 0, "");
        const many = g.slot_counts.items.len > 1;
        try o.ln(a, 0, try g.print("boink_sn = |boink_sl, {s}|", .{if (many) "boink_i" else "_boink_i"}));
        if (many) try o.ln(a, 1, "match boink_i {");
        for (g.slot_counts.items, 0..) |kids, k| {
            var sum: std.ArrayList(u8) = .empty;
            for (kids, 0..) |sk, i| {
                if (i > 0) try sum.appendSlice(a, " + ");
                const name = g.own_slots[sk.idx].name;
                if (sk.fb > 0) try sum.print(a, "(if (boink_sl.{s}.n == 0) {d} else boink_sl.{s}.n)", .{ name, sk.fb, name }) else try sum.print(a, "boink_sl.{s}.n", .{name});
            }
            if (!many) {
                try o.ln(a, 1, sum.items);
            } else if (k + 1 == g.slot_counts.items.len) try o.ln(a, 2, try g.print("_ => {s}", .{sum.items})) else try o.ln(a, 2, try g.print("{d} => {s}", .{ k, sum.items }));
        }
        if (many) try o.ln(a, 1, "}");
    }

    /// The slot record field of slot `boink_o.i`, then `tail`: a field, or a match on the number.
    fn slotSelect(g: *Gen, o: *Out, ind: usize, head: []const u8, tail: []const u8) !void {
        const a = g.a;
        if (g.own_slots.len == 1) return o.ln(a, ind, try g.print("{s}boink_sl.{s}{s}", .{ head, g.own_slots[0].name, tail }));
        try o.ln(a, ind, try g.print("{s}match boink_o.i {{", .{head}));
        for (g.own_slots, 0..) |sl, k| {
            if (k + 1 == g.own_slots.len) try o.ln(a, ind + 1, try g.print("_ => boink_sl.{s}{s}", .{ sl.name, tail })) else try o.ln(a, ind + 1, try g.print("{d} => boink_sl.{s}{s}", .{ k, sl.name, tail }));
        }
        try o.ln(a, ind, "}");
    }

    /// A hole of the op list (not in a part: a part's view has its own scopes) names paths.
    fn opMasks(g: *const Gen) bool {
        for (g.texts.items) |arm| if (arm.part == null and arm.deps != 0 and !g.isAll(arm.deps)) return true;
        return false;
    }

    /// C4: the frame of a dynamic slot's content, `k` its env depth and `a<c>` the arguments
    /// of snippet `c`; outside content nothing reads the default arguments. A function, so
    /// that each use has its own type (a component is generic in its model).
    /// The body of a view function: tree `tb`, after `boink_cd`, the one default frame of the
    /// function when the tree reads it (C4): one type for every frame, so that the arguments
    /// a content does not set take their types from the content that sets them.
    fn treeLines(g: *Gen, o: *Out, tb: Buf) !void {
        if (!usesWord(tb.text.items, "boink_cd")) return o.lines(g.a, 1, tb);
        try o.ln(g.a, 1, "{");
        try o.ln(g.a, 2, "boink_cd = boink_cn0({})");
        try o.lines(g.a, 2, tb);
        try o.ln(g.a, 1, "}");
    }

    fn emitCn0(g: *Gen, o: *Out) !void {
        const a = g.a;
        var b: std.ArrayList(u8) = .empty;
        try b.appendSlice(a, "boink_cn0 = |_| { k: 0.U64");
        for (g.arg_snips.items, 0..) |sn, c| {
            try b.print(a, ", a{d}: {{", .{c});
            for (0..sn.params.len) |pos| try b.print(a, "{s} p{d}: |_, _, _| crash \"boink: no slot argument\"", .{ if (pos == 0) "" else ",", pos });
            try b.appendSlice(a, " }");
        }
        try b.appendSlice(a, " }");
        try o.ln(a, 0, "");
        try o.ln(a, 0, b.items);
    }

    /// Some handler of the component's op list has a mask of its write modes (`Arm.modes`).
    fn compModes(g: *const Gen) bool {
        if (!g.component) return false;
        for (g.acts.items) |arm| if (arm.part == null and arm.modes != null) return true;
        return g.compModesWith();
    }

    /// `compModes` for the acts with the root's `Ctx` of a route file (RT2): their own table,
    /// `boink_modes_with`.
    fn compModesWith(g: *const Gen) bool {
        if (!g.component) return false;
        for (g.acts_with.items) |arm| if (arm.part == null and arm.modes != null) return true;
        return false;
    }

    fn emitOps(g: *Gen, o: *Out, root: VNode) !void {
        const a = g.a;
        _ = try g.specList(&.{root});
        const C = g.component;
        const M = g.model;
        // C4: `boink_cn` after the props, in a module with content for a dynamic slot; the
        // op list starts with the default `boink_cn0`.
        const sp = if (C) (if (g.cn) "boink_step, boink_props, boink_cn, " else "boink_step, boink_props, ") else if (g.cn) "boink_cn, " else "";
        const cs: []const u8 = if (g.cn) "_, " else "";
        const cnp: []const u8 = if (g.cn) "boink_cn, " else "";
        const slotted = C and g.own_slots.len > 0;
        const sl_p = if (slotted) "boink_sl, " else "";
        const any_with = mainArms(g.acts_with.items) > 0;
        // An await in the op list (op 17), a plain view (its awaits, AW11) or a component (its
        // `ops` takes the settle, AW6.3a): `ops` takes the platform's settle, and each op gets it.
        const settles = g.op_settle or g.raw_ops.items.len > 0 or g.comp_ops.items.len > 0;
        const sx = if (settles) ", boink_settle!" else "";
        try o.ln(a, 0, "");
        try o.ln(a, 0, "# ---- template ops (docs/TEMPLATES_DESIGN.md 5.10) ----");
        try o.ln(a, 0, "# The ops as data: `c` the op code (100: the ops of a component, 101: a plain view), `n`, `a`, `b` as");
        try o.ln(a, 0, "# in `Template.Op`, `i` the hole, keys or handler number (a component, a view), `j` the second number");
        try o.ln(a, 0, "# (the watched hole of an each, the branch table of a switch, 1 for a handler with a Ctx).");
        const ty = "List({ c : U8, n : U32, a : Str, b : Str, i : U64, j : U64 })";
        // The label table (docs/BOINK_WRITES.md 3.1, W1): op 7 with `n` 2 around the
        // root of each template, naming the bits of its masks: the paths the module reads
        // and writes, at their depth since W3, in order of first use.
        // A component's table names relative paths of its bindable props (AW14b): the engine
        // joins each to the place of its bind in the use's write base (rule R, CB1). Without a table a mask is all; a component
        // with no hole of the op list that names a path has none.
        const labelled = g.hasTable();
        if (labelled) {
            var names: std.ArrayList(u8) = .empty;
            for (g.paths.items, 0..) |q, i| {
                if (i > 0) try names.append(a, ' ');
                try names.appendSlice(a, q);
            }
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# The names of the mask bits in `b`: paths of the model (a list's items are one path).");
            try o.ln(a, 0, "boink_labels : Str");
            try o.ln(a, 0, try g.print("boink_labels = \"{s}\"", .{names.items}));
        }
        for (g.spec_lists.items, 0..) |list, k| {
            try o.ln(a, 0, "");
            try o.ln(a, 0, try g.print("boink_spec_{d} : {s}", .{ k, ty }));
            try o.ln(a, 0, try g.print("boink_spec_{d} = [", .{k}));
            if (labelled and !inList32(g.content_lists.items, @intCast(k))) try o.ln(a, 1, try g.print("{s},", .{table_spec}));
            for (list) |sl| {
                const mapped = for (g.spec_bufs.items) |sb| {
                    if (sb.text.items.ptr == sl.ptr) break sb;
                } else null;
                if (mapped) |sb| {
                    var line = sb;
                    try line.s(a, ",");
                    try o.lines(a, 1, line);
                } else try o.ln(a, 1, try g.print("{s},", .{sl}));
            }
            try o.ln(a, 0, "]");
        }
        if (g.branch_tables.items.len > 0) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# The op list of a switch branch: table, key.");
            if (!C) try o.ln(a, 0, try g.print("boink_branch : U64, Str -> {s}", .{ty}));
            var uses_key = false;
            for (g.branch_tables.items) |bt| if (bt != .keyed) {
                uses_key = true;
            };
            try o.ln(a, 0, try g.print("boink_branch = |boink_bt, {s}|", .{if (uses_key) "boink_key" else "_boink_key"}));
            try o.ln(a, 1, "match boink_bt {");
            for (g.branch_tables.items, 0..) |bt, k| switch (bt) {
                .keyed => |id| try o.ln(a, 2, try g.print("{d} => boink_spec_{d}", .{ k, id })),
                .arms => |ids| {
                    var line: std.ArrayList(u8) = .empty;
                    try line.print(a, "{d} => ", .{k});
                    for (ids, 0..) |id, i| {
                        if (i + 1 == ids.len) try line.print(a, "boink_spec_{d}", .{id}) else try line.print(a, "if (boink_key == \"{d}\") boink_spec_{d} else ", .{ i, id });
                    }
                    try o.ln(a, 2, line.items);
                },
                .task => |t| if (t.title) try o.ln(a, 2, try g.print("{d} => [{{ c: 8, n: 0, a: \"title\", b: boink_key, i: 0, j: 0 }}]", .{k})) else try o.ln(a, 2, try g.print("{d} => [{s}{{ c: 8, n: {d}, a: \"task\", b: \"{s} ${{boink_key}}\", i: {d}, j: 1 }}]", .{ k, if (labelled) table_spec ++ ", " else "", t.n, t.name_lit[1 .. t.name_lit.len - 1], t.act })),
            };
            try o.ln(a, 2, "_ => []");
            try o.ln(a, 1, "}");
        }
        if (g.comp_ops.items.len > 0) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# The ops of the components used here.");
            // BG4: in a component, `_scope` or `_props` when no use reads it (a use that passes
            // none of its props reads only `scope`).
            var comp_sp: []const u8 = sp;
            var reads_cn = false;
            for (g.comp_ops.items) |c| reads_cn = reads_cn or usesWord(c.text.items, "boink_cn");
            const comp_cn: []const u8 = if (!g.cn) "" else if (reads_cn) "boink_cn, " else "_boink_cn, ";
            if (C) {
                var reads_scope = false;
                var reads_props = false;
                for (g.comp_ops.items) |c| {
                    reads_scope = reads_scope or usesWord(c.text.items, "boink_step");
                    reads_props = reads_props or usesWord(c.text.items, "boink_props");
                }
                comp_sp = try g.print("{s}boink_step, {s}boink_props, {s}", .{ if (reads_scope) "" else "_", if (reads_props) "" else "_", comp_cn });
            } else comp_sp = comp_cn;
            // A component with slots (C3): a use's content can forward one, so it takes the record.
            var comp_sl: []const u8 = "";
            if (slotted) {
                comp_sl = "_boink_sl, ";
                for (g.comp_ops.items) |c| if (usesWord(c.text.items, "boink_sl")) {
                    comp_sl = "boink_sl, ";
                };
            }
            try o.ln(a, 0, try g.print("boink_comp = |{s}{s}boink_n, boink_cx, boink_st, boink_settle!|", .{ comp_sp, comp_sl }));
            try o.ln(a, 1, "match boink_n {");
            for (g.comp_ops.items, 0..) |c, k| try o.lines(a, 2, try armBuf(a, k, c));
            try o.ln(a, 2, "_ => []");
            try o.ln(a, 1, "}");
        }
        if (g.raw_ops.items.len > 0) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# The plain views used here, lowered at run time.");
            // The template's settle settles an await in the view (AW11).
            try o.ln(a, 0, try g.print("boink_raw : U64, (Template.Block -> Ctx({s})), (Template.Block, View({s}) => {{}}) -> Template({s})", .{ M, M, M }));
            try o.ln(a, 0, "boink_raw = |boink_n, boink_cx, boink_settle!|");
            try o.ln(a, 1, "match boink_n {");
            for (g.raw_ops.items, 0..) |_, k| try o.ln(a, 2, try g.print("{d} => Template.lower_settle(boink_raw_{d}, boink_cx, boink_settle!)", .{ k, k }));
            try o.ln(a, 2, "_ => Template.{ ops: [], gates: [] }");
            try o.ln(a, 1, "}");
            // Each view as an annotated top-level value. Roc nightly 67e986d: `--opt=speed`
            // (lambda-set specialization) of `lower_settle` on an unannotated top-level view
            // with an `each_window` (`Ui.table`) did not finish in 600 s; annotated, 8 s.
            // A local annotation or an annotated wrapper function does not help.
            for (g.raw_ops.items, 0..) |r, k| {
                try o.ln(a, 0, "");
                try o.ln(a, 0, try g.print("boink_raw_{d} : View({s})", .{ k, M }));
                try o.ln(a, 0, try g.print("boink_raw_{d} = {s}", .{ k, r }));
            }
        }
        // The stubs, made one time for each op list.
        try o.ln(a, 0, "");
        try o.ln(a, 0, "boink_stubs = |{}| { text: Box.box(|_| \"\"), keys: Box.box(|_| []), act: Box.box(|boink_c| boink_c.model), branch: Box.box(|_| Template.{ ops: [], gates: [] }) }");
        // The box functions.
        if (mainArms(g.texts.items) > 0) {
            try o.ln(a, 0, "");
            if (!C) try o.ln(a, 0, try g.print("boink_tb : {s}U64 -> Box((Template.Call({s}) -> Str))", .{ cs, M }));
            try o.ln(a, 0, try g.print("boink_tb = |{s}boink_i| Box.box(|boink_c| boink_texts(boink_i, {s}Box.unbox(boink_c.model), boink_c.env, 0))", .{ sp, sp }));
        }
        if (mainArms(g.keys.items) > 0) {
            try o.ln(a, 0, "");
            if (!C) try o.ln(a, 0, try g.print("boink_kb : {s}U64 -> Box((Template.Call({s}) -> List(Str)))", .{ cs, M }));
            try o.ln(a, 0, try g.print("boink_kb = |{s}boink_i| Box.box(|boink_c| boink_keys(boink_i, {s}Box.unbox(boink_c.model), boink_c.env, 0))", .{ sp, sp }));
        }
        if (mainArms(g.acts.items) > 0) {
            try o.ln(a, 0, "");
            if (g.acts_mask) {
                // The act's arm mask goes to the host (kind 10, `arm`; BOINK_RUN_WRITES 3.3).
                try o.ln(a, 0, "# A pure act with arms gives its arm mask; the host joins the sets of the arms that ran.");
                try o.ln(a, 0, try g.print("boink_ab : {s}U64, (Template.Block -> Ctx({s})) -> Box((Template.Call({s}) => Box({s})))", .{ cs, M, M, M }));
                try o.ln(a, 0, try g.print("boink_ab = |{s}boink_i, boink_cx| Box.box(|boink_c| {{", .{cnp}));
                try o.ln(a, 1, try g.print("(boink_m, boink_a) = boink_acts(boink_i, {s}Box.unbox(boink_c.model), boink_c.env, 0, boink_c.ev)", .{cnp}));
                try o.ln(a, 1, "if boink_a != 0 {");
                try o.ln(a, 2, "Ctx.edit!(boink_cx(boink_c.block), \"arm\", boink_a.to_str())");
                try o.ln(a, 1, "}");
                try o.ln(a, 1, "Box.box(boink_m)");
                try o.ln(a, 0, "})");
            } else {
                if (!C) try o.ln(a, 0, try g.print("boink_ab : {s}U64 -> Box((Template.Call({s}) => Box({s})))", .{ cs, M, M }));
                try o.ln(a, 0, try g.print("boink_ab = |{s}boink_i| Box.box(|boink_c| Box.box(boink_acts(boink_i, {s}Box.unbox(boink_c.model), boink_c.env, 0, boink_c.ev)))", .{ sp, sp }));
            }
        }
        // A component's write modes for each handler (CB1, `bindModes`).
        if (g.compModes()) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# The mask of each handler's write modes: the `modes` of the bindable props it writes.");
            try o.ln(a, 0, "boink_modes = |boink_props, boink_i|");
            try o.ln(a, 1, "match boink_i {");
            for (g.acts.items, 0..) |arm, k| if (arm.part == null) if (arm.modes) |m| try o.ln(a, 2, try g.print("{d} => {s}", .{ k, m }));
            try o.ln(a, 2, "_ => 7");
            try o.ln(a, 1, "}");
            if (g.compModesWith()) {
                try o.ln(a, 0, "");
                try o.ln(a, 0, "boink_modes_with = |boink_props, boink_i|");
                try o.ln(a, 1, "match boink_i {");
                for (g.acts_with.items, 0..) |arm, k| if (arm.part == null) if (arm.modes) |m| try o.ln(a, 2, try g.print("{d} => {s}", .{ k, m }));
                try o.ln(a, 2, "_ => 7");
                try o.ln(a, 1, "}");
            }
        }
        // One op from its spec.
        const cx = if (any_with or g.acts_mask or g.branch_tables.items.len > 0 or g.op_settle) "boink_cx" else "_boink_cx";
        if (g.op_settle) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# The start box of an await (op 17, docs/BOINK_TASK_WRITES.md 4.3): the host calls it with");
            try o.ln(a, 0, "# the pending part's block (the task's owner) and the key; the settle gives the platform");
            try o.ln(a, 0, "# that block and the part, and the platform lowers the part and swaps it in.");
            try o.ln(a, 0, "# The start gets the model and the env of the call: a task binds the items it reads there.");
            try o.ln(a, 0, try g.print("boink_aw = |{s}boink_j, boink_cx, boink_settle!| {{", .{try std.mem.replaceOwned(u8, a, sp, "boink_cn, ", "_boink_cn, ")}));
            try o.ln(a, 1, "boink_s = match boink_j {");
            for (g.awaits.items, 0..) |aw, id| if (aw.outer == null) try o.ln(a, 2, try g.print("{d} => boink_await_{d}{s}", .{ id, id, if (C) "(boink_step, boink_props)" else "" }));
            try o.ln(a, 2, try g.print("_ => crash \"boink: no await ${{boink_j.to_str()}} in {s}\"", .{g.opts.file}));
            try o.ln(a, 1, "}");
            try o.ln(a, 1, "Box.box(");
            try o.ln(a, 2, "|boink_c| {");
            // The settle closure captures the block only (TC1). A closure that reads
            // `boink_c.block` captures all of `boink_c`, with the model box: the pending task
            // then holds the model, and the next write copies each refcounted part of it.
            try o.ln(a, 3, "boink_b = boink_c.block");
            try o.ln(a, 3, "boink_s(Box.unbox(boink_c.model), boink_c.env, 0, boink_c.ev, boink_cx(boink_b), |boink_p| boink_settle!(boink_b, boink_p))");
            try o.ln(a, 3, "boink_c.model");
            try o.ln(a, 2, "},");
            try o.ln(a, 1, ")");
            try o.ln(a, 0, "}");
        }
        try o.ln(a, 0, "");
        // Only an await or a switch branch with a plain view reads the settle in an op.
        const ox = if (settles and !g.op_settle and g.branch_tables.items.len == 0) ", _boink_settle!" else sx;
        // BG2: in a component every arm below but the last reads `scope, props`; with none of them, `_scope, _props`.
        const op_arms = mainArms(g.texts.items) > 0 or mainArms(g.keys.items) > 0 or g.branch_tables.items.len > 0 or g.op_settle or mainArms(g.acts.items) > 0 or any_with;
        const op_sp = if (!op_arms) try underscored(a, sp) else sp;
        // A component with slots (JF7): its switch branches can hold a slot, so `boink_op`
        // passes the slot record to `boink_list`.
        const op_sl = if (slotted and g.branch_tables.items.len > 0) "boink_sl, " else "";
        try o.ln(a, 0, try g.print("boink_op = |{s}{s}boink_o, {s}, boink_st{s}| {{", .{ op_sp, op_sl, cx, ox }));
        try o.ln(a, 1, "boink_code = boink_o.c");
        try o.ln(a, 1, "match boink_code {");
        // One box function for each table, so each table has one call site (no inlined copies).
        const tb = try g.print("boink_tb({s}boink_o.i)", .{sp});
        if (mainArms(g.texts.items) > 0) {
            try o.ln(a, 2, try g.print("3 | 5 | 11 | 12 | 13 | 14 => {{ code: boink_code, n: 0, a: boink_o.a, b: boink_o.b, text: {s}, keys: boink_st.keys, act: boink_st.act, branch: boink_st.branch }}", .{tb}));
        }
        if (mainArms(g.keys.items) > 0) {
            const kb = try g.print("boink_kb({s}boink_o.i)", .{sp});
            // A windowed each (MC4b): `n` 1, its edges hole in `j`.
            const et = if (g.op_window) try g.print("if (boink_o.n == 1) boink_tb({s}boink_o.j) else boink_st.text", .{sp}) else "boink_st.text";
            try o.ln(a, 2, try g.print("4 => {{ code: 4, n: 0, a: \"\", b: boink_o.b, text: {s}, keys: {s}, act: boink_st.act, branch: boink_st.branch }}", .{ et, kb }));
            // BG3: op 9 (an each with `select=` or outer fields) always adds a text arm, so an
            // each without a text arm never gives op 9, and `boink_tb` does not exist then.
            if (mainArms(g.texts.items) > 0) {
                try o.ln(a, 2, try g.print("9 => {{ code: 9, n: boink_o.n, a: \"\", b: boink_o.b, text: boink_tb({s}boink_o.j), keys: {s}, act: boink_st.act, branch: boink_st.branch }}", .{ sp, kb }));
            }
        }
        if (g.branch_tables.items.len > 0) {
            const br = if (C)
                try g.print("Template.{{ ops: boink_list({s}{s}boink_branch(boink_o.j, boink_c.ev), boink_cx, boink_st{s}), gates: [] }}", .{ sp, op_sl, sx })
            else if (g.raw_ops.items.len > 0)
                try g.print("boink_tmpl({s}boink_branch(boink_o.j, boink_c.ev), boink_cx, boink_st{s})", .{ cnp, sx })
            else
                try g.print("Template.{{ ops: boink_list({s}boink_branch(boink_o.j, boink_c.ev), boink_cx, boink_st{s}), gates: [] }}", .{ cnp, sx });
            try o.ln(a, 2, try g.print("6 => {{ code: 6, n: boink_o.n, a: \"\", b: boink_o.b, text: {s}, keys: boink_st.keys, act: boink_st.act, branch: Box.box(|boink_c| {s}) }}", .{ tb, br }));
        }
        if (g.op_settle) {
            try o.ln(a, 2, try g.print("17 => {{ code: 17, n: 0, a: \"\", b: boink_o.b, text: {s}, keys: boink_st.keys, act: boink_aw({s}boink_o.j, boink_cx, boink_settle!), branch: boink_st.branch }}", .{ tb, sp }));
        }
        if (mainArms(g.acts.items) > 0 or any_with) {
            const ab = try g.print("boink_ab({s}boink_o.i{s})", .{ if (g.acts_mask) cnp else sp, if (g.acts_mask) ", boink_cx" else "" });
            const wb = try g.print("Box.box(|boink_c| Box.box(boink_acts_with!(boink_o.i, {s}Box.unbox(boink_c.model), boink_c.env, 0, boink_c.ev, boink_cx(boink_c.block))))", .{if (C) sp else cnp});
            const act = if (!any_with) ab else if (mainArms(g.acts.items) == 0) wb else try g.print("if (boink_o.j == 1) {s} else {s}", .{ wb, ab });
            const code = if (g.compModesWith())
                "if (boink_code >= 20) 20 + U8.bitwise_and(boink_code - 20, if (boink_o.j == 1) boink_modes_with(boink_props, boink_o.i) else boink_modes(boink_props, boink_o.i)) else boink_code"
            else if (g.compModes()) "if (boink_code >= 20) 20 + U8.bitwise_and(boink_code - 20, boink_modes(boink_props, boink_o.i)) else boink_code" else "boink_code";
            try o.ln(a, 2, try g.print("8 | 20 | 21 | 22 | 23 | 24 | 25 | 26 | 27 => {{ code: {s}, n: boink_o.n, a: boink_o.a, b: boink_o.b, text: boink_st.text, keys: boink_st.keys, act: {s}, branch: boink_st.branch }}", .{ code, act }));
        }
        try o.ln(a, 2, "_ => { code: boink_code, n: boink_o.n, a: boink_o.a, b: boink_o.b, text: boink_st.text, keys: boink_st.keys, act: boink_st.act, branch: boink_st.branch }");
        try o.ln(a, 1, "}");
        try o.ln(a, 0, "}");
        // The loop.
        const has_comp = g.comp_ops.items.len > 0;
        const has_raw = g.raw_ops.items.len > 0;
        try o.ln(a, 0, "");
        if (has_raw) {
            // A plain view brings its gates: fold ops and gates, renumbering its gate ops.
            try o.ln(a, 0, try g.print("boink_tmpl : {s}List({{ c : U8, n : U32, a : Str, b : Str, i : U64, j : U64 }}), (Template.Block -> Ctx({s})), _{s} -> Template({s})", .{ cs, M, if (settles) try g.print(", (Template.Block, View({s}) => {{}})", .{M}) else "", M }));
            try o.ln(a, 0, try g.print("boink_tmpl = |{s}boink_spec, boink_cx, boink_st{s}| {{", .{ cnp, sx }));
            try o.ln(a, 1, "boink_acc = boink_spec.fold(");
            try o.ln(a, 2, "{ ops: [], gates: [] },");
            try o.ln(a, 2, "|boink_a, boink_o|");
            try o.ln(a, 3, "if (boink_o.c == 101) {");
            try o.ln(a, 4, "boink_lt = boink_raw(boink_o.i, boink_cx, boink_settle!)");
            try o.ln(a, 4, "boink_base = boink_a.gates.len().to_u32_wrap()");
            try o.ln(a, 4, "boink_ops = Template.ops_of(boink_lt).map(|boink_p| if (boink_p.code == 9 and boink_p.n >= 2) { ..boink_p, n: boink_p.n + boink_base } else boink_p)");
            try o.ln(a, 4, "{ ops: boink_a.ops.concat(boink_ops), gates: boink_a.gates.concat(Template.gates_of(boink_lt)) }");
            if (has_comp) {
                try o.ln(a, 3, "} else if (boink_o.c == 100) {");
                try o.ln(a, 4, try g.print("{{ ops: boink_a.ops.concat(boink_comp({s}boink_o.i, boink_cx, boink_st, boink_settle!)), gates: boink_a.gates }}", .{cnp}));
            }
            try o.ln(a, 3, "} else {");
            try o.ln(a, 4, try g.print("{{ ops: boink_a.ops.append(boink_op({s}boink_o, boink_cx, boink_st{s})), gates: boink_a.gates }}", .{ cnp, sx }));
            try o.ln(a, 3, "},");
            try o.ln(a, 1, ")");
            try o.ln(a, 1, "Template.{ ops: boink_acc.ops, gates: boink_acc.gates }");
            try o.ln(a, 0, "}");
            try o.ln(a, 0, "");
        } else {
            if (!C) try o.ln(a, 0, try g.print("boink_list : {s}List({{ c : U8, n : U32, a : Str, b : Str, i : U64, j : U64 }}), (Template.Block -> Ctx({s})), _{s} -> List(Template.Op({s}))", .{ cs, M, if (settles) try g.print(", (Template.Block, View({s}) => {{}})", .{M}) else "", M }));
            if (slotted) {
                // The slots (JF7): op 102 gives the ops of a slot, op 103 an element whose kid
                // count adds the roots of its slots.
                const slot_call = if (g.slot_fallbacks) try g.print("boink_slot({s}boink_sl, boink_o, boink_cx, boink_st{s})", .{ sp, sx }) else "boink_slot(boink_sl, boink_o)";
                var body: std.ArrayList(u8) = .empty;
                if (g.list_slot) try body.print(a, "if (boink_o.c == 102) boink_a.concat({s}) else ", .{slot_call});
                if (g.list_dslot) try body.print(a, "if (boink_o.c == 104) boink_a.concat(boink_dslot({s}boink_sl, boink_o, boink_cx, boink_st{s})) else ", .{ sp, sx });
                if (g.list_count) try body.print(a, "if (boink_o.c == 103) boink_a.append(boink_op({s}{s}{{ ..boink_o, c: 1, n: boink_o.n + boink_sn(boink_sl, boink_o.i) }}, boink_cx, boink_st{s})) else ", .{ sp, op_sl, sx });
                if (has_comp) try body.print(a, "if (boink_o.c == 100) boink_a.concat(boink_comp({s}boink_sl, boink_o.i, boink_cx, boink_st, boink_settle!)) else ", .{sp});
                try body.print(a, "boink_a.append(boink_op({s}{s}boink_o, boink_cx, boink_st{s}))", .{ sp, op_sl, sx });
                // A slot only in content (forwarded, C3): the list passes no slot record on.
                const list_sl = if (g.list_slot or g.list_dslot or g.list_count or has_comp or op_sl.len > 0) "boink_sl, " else "_boink_sl, ";
                try o.ln(a, 0, try g.print("boink_list = |{s}{s}boink_spec, boink_cx, boink_st{s}|", .{ sp, list_sl, sx }));
                try o.ln(a, 1, try g.print("boink_spec.fold([], |boink_a, boink_o| {s})", .{body.items}));
                try g.emitSlotFns(o, sp, sx);
            } else if (has_comp) {
                try o.ln(a, 0, try g.print("boink_list = |{s}boink_spec, boink_cx, boink_st{s}|", .{ sp, sx }));
                try o.ln(a, 1, try g.print("boink_spec.fold([], |boink_a, boink_o| if (boink_o.c == 100) boink_a.concat(boink_comp({s}boink_o.i, boink_cx, boink_st, boink_settle!)) else boink_a.append(boink_op({s}boink_o, boink_cx, boink_st{s})))", .{ sp, sp, sx }));
            } else {
                try o.ln(a, 0, try g.print("boink_list = |{s}boink_spec, boink_cx, boink_st{s}| boink_spec.map(|boink_o| boink_op({s}boink_o, boink_cx, boink_st{s}))", .{ sp, sx, sp, sx }));
            }
        }
        // The content of component uses (JF7): its own folds, one for each depth of content,
        // so neither `boink_list` nor a content fold calls itself (jf7-stack.md 8.5.2, 8.6).
        for (g.folds.items, 0..) |fd, k| try g.emitFold(o, @intCast(k), fd, sp, sx, op_sl);
        try o.ln(a, 0, "");
        const st = if (settles) "boink_settle!" else "_boink_settle!";
        if (C) {
            // A component's `ops` takes the settle of its parent's `ops` (AW6.3a, D1), `_` when
            // nothing in it settles.
            try o.ln(a, 0, try g.print("boink_template = |boink_step, boink_props, {s}boink_cx, boink_st, {s}| boink_list(boink_step, boink_props, {s}{s}boink_spec_0, boink_cx, boink_st{s})", .{ sl_p, st, if (g.cn) "boink_cn0({}), " else "", sl_p, sx }));
        } else {
            try o.ln(a, 0, try g.print("boink_template : (Template.Block -> Ctx({s})), (Template.Block, View({s}) => {{}}) -> Template({s})", .{ M, M, M }));
            if (has_raw) {
                try o.ln(a, 0, try g.print("boink_template = |boink_cx, {s}| boink_tmpl({s}boink_spec_0, boink_cx, boink_stubs({{}}){s})", .{ st, if (g.cn) "boink_cn0({}), " else "", sx }));
            } else {
                try o.ln(a, 0, try g.print("boink_template = |boink_cx, {s}| Template.{{ ops: boink_list({s}boink_spec_0, boink_cx, boink_stubs({{}}){s}), gates: [] }}", .{ st, if (g.cn) "boink_cn0({}), " else "", sx }));
            }
        }
    }

    /// The model with the list of `info` changed by `op` (`.update(...)`).
    fn listWrite(g: *Gen, info: EachInfo, op: []const u8) ![]const u8 {
        const sa = g.sargs();
        switch (info.src.root) {
            .field => |fname| {
                // { ..m, f: { ..m.f, a: m.f.a<op> } }; in a component the `over` of the
                // bindable prop `f`, on its value: |boink_s| { ..boink_s, a: boink_s.a<op> }.
                var cur = if (g.component) "boink_s" else try g.print("boink_m.{s}", .{fname});
                var pre: std.ArrayList(u8) = .empty;
                var post: std.ArrayList(u8) = .empty;
                if (!g.component) {
                    try pre.print(g.a, "{{ ..boink_m, {s}: ", .{fname});
                    try post.appendSlice(g.a, " }");
                }
                for (info.src.path) |p| {
                    try pre.print(g.a, "{{ ..{s}, {s}: ", .{ cur, p });
                    try post.appendSlice(g.a, " }");
                    cur = try g.print("{s}.{s}", .{ cur, p });
                }
                const body = try g.print("{s}{s}{s}{s}", .{ pre.items, cur, op, post.items });
                if (g.component) return g.print("(boink_props.{s}.over)(boink_m, boink_env, boink_d, |boink_s| {s})", .{ fname, body });
                return body;
            },
            .item => |j| {
                var cur: []const u8 = "boink_x";
                var pre: std.ArrayList(u8) = .empty;
                var post: std.ArrayList(u8) = .empty;
                for (info.src.path) |p| {
                    try pre.print(g.a, "{{ ..{s}, {s}: ", .{ cur, p });
                    try post.appendSlice(g.a, " }");
                    cur = try g.print("{s}.{s}", .{ cur, p });
                }
                return g.print("boink_over_{d}({s}boink_m, boink_env, boink_d, |boink_x| {s}{s}{s}{s})", .{ j, sa, pre.items, cur, op, post.items });
            },
            // An each over a payload list (JF5): through the updater.
            .payload => return (try g.writePlace("boink_m", info.src, try Buf.of(g.a, try g.print("{s}{s}", .{ try g.oldOf(info.src), op })), true)).text.items,
            // An each over a part value has no write (AW6.4), nor one over an iterated value
            // (IT1): the analysis reports it.
            .model, .part, .arg, .iter => unreachable,
        }
    }
};

/// `text` has the identifier `name`, not as a part of a longer one.
fn hasIdent(text: []const u8, name: []const u8) bool {
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, text, at, name)) |i| {
        at = i + name.len;
        const before = i > 0 and (std.ascii.isAlphanumeric(text[i - 1]) or text[i - 1] == '_');
        const after = at < text.len and (std.ascii.isAlphanumeric(text[at]) or text[at] == '_');
        if (!before and !after) return true;
    }
    return false;
}

/// `boink_step, boink_props, boink_cn, ` as `_boink_step, _boink_props, _boink_cn, `: each parameter unused.
fn underscored(a: Allocator, ps: []const u8) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    var it = std.mem.splitSequence(u8, ps, ", ");
    while (it.next()) |p| if (p.len > 0) try o.print(a, "_{s}, ", .{p});
    return o.items;
}

/// `a`, `b` and `c`.
fn joinAnd(a: Allocator, names: []const []const u8) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    for (names, 0..) |n, k| try o.print(a, "{s}{s}", .{ if (k == 0) "" else if (k + 1 == names.len) " and " else ", ", n });
    return o.items;
}

/// `a`, `a or b`, `a, b or c`.
fn joinOr(a: Allocator, names: []const []const u8) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    for (names, 0..) |n, k| try o.print(a, "{s}{s}", .{ if (k == 0) "" else if (k + 1 == names.len) " or " else ", ", n });
    return o.items;
}

/// `word` in `text` as a whole name (not part of a longer one).
/// `name` is bound by a Roc binder in `toks`: a lambda parameter (`|a, name|`) or a local
/// (`name = e` at a statement start). For the hint of a free `ctx` (4.5.1).
fn bindsName(buf: []const u8, toks: []const lex.Tok, name: []const u8) bool {
    for (toks, 0..) |t, i| {
        if (t.kind != .lower or !std.mem.eql(u8, buf[t.start..t.end], name)) continue;
        const prev: ?lex.Kind = if (i > 0) toks[i - 1].kind else null;
        const next: ?lex.Kind = if (i + 1 < toks.len) toks[i + 1].kind else null;
        if ((prev == .pipe or prev == .comma) and (next == .pipe or next == .comma)) return true;
        if (next == .eq and (i == 0 or t.nl_before or t.semi)) return true;
    }
    return false;
}

fn usesWord(text: []const u8, word: []const u8) bool {
    var p: usize = 0;
    while (std.mem.indexOfPos(u8, text, p, word)) |at| {
        const before_ok = at == 0 or !isNameChar(text[at - 1]);
        const e = at + word.len;
        const after_ok = e >= text.len or !isNameChar(text[e]);
        if (before_ok and after_ok) return true;
        p = at + 1;
    }
    return false;
}

fn isNameChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '!' or c == '$';
}

/// The name of content fold `f` (C3): `boink_kl`, `boink_kl1`, ... (`base` `boink_kc` for its uses).
fn foldName(a: Allocator, base: []const u8, f: u32) ![]const u8 {
    return if (f == 0) base else std.fmt.allocPrint(a, "{s}{d}", .{ base, f });
}

/// A slot render among `kids` (JF7): the kid list is joined with the slot's.
fn hasSlotKid(kids: []const VNode) bool {
    for (kids) |k| if (k == .slot) return true;
    return false;
}

fn isFlat(n: VNode) bool {
    return switch (n) {
        .text, .text_of, .raw, .comp, .sub, .slot, .note => true,
        .el => |el| blk: {
            var non_text: usize = 0;
            for (el.kids) |kid| {
                if (kid != .text and kid != .text_of and kid != .note) non_text += 1;
                if (!isFlat(kid)) break :blk false;
            }
            break :blk non_text <= 1;
        },
        .show => |s| isFlat(s.kid.*),
        .each => |e| isFlat(e.kid.*),
        .key => |k| isFlat(k.kid.*),
        .switch_, .await_ => false,
    };
}

/// Decode the HTML entities of static text.
pub fn decode(a: Allocator, s: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, s, '&') == null) return s;
    var o: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '&') {
            if (std.mem.indexOfScalarPos(u8, s, i, ';')) |semi| {
                const name = s[i + 1 .. semi];
                const named = [_]struct { []const u8, []const u8 }{ .{ "amp", "&" }, .{ "lt", "<" }, .{ "gt", ">" }, .{ "quot", "\"" }, .{ "apos", "'" }, .{ "nbsp", "\u{a0}" } };
                var done = false;
                for (named) |nm| if (std.mem.eql(u8, nm[0], name)) {
                    try o.appendSlice(a, nm[1]);
                    done = true;
                };
                if (!done and name.len > 1 and name[0] == '#') {
                    const cp = if (name[1] == 'x' or name[1] == 'X') std.fmt.parseInt(u21, name[2..], 16) catch null else std.fmt.parseInt(u21, name[1..], 10) catch null;
                    if (cp) |c| {
                        var tmp: [4]u8 = undefined;
                        const n = std.unicode.utf8Encode(c, &tmp) catch 0;
                        if (n > 0) {
                            try o.appendSlice(a, tmp[0..n]);
                            done = true;
                        }
                    }
                }
                if (done) {
                    i = semi + 1;
                    continue;
                }
            }
        }
        try o.append(a, s[i]);
        i += 1;
    }
    return o.items;
}

/// Runs of white space become one space.
fn collapse(a: Allocator, s: []const u8) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    var ws = false;
    for (s) |c| {
        if (c == ' ' or c == '\t' or c == '\n' or c == '\r') {
            if (!ws) try o.append(a, ' ');
            ws = true;
        } else {
            try o.append(a, c);
            ws = false;
        }
    }
    return o.items;
}

fn collectSnippets(a: Allocator, src: []const u8, nodes: []const parse.Node, out: *std.ArrayList(*const parse.Snippet)) !void {
    for (nodes) |*n| switch (n.*) {
        .snippet => |*s| {
            try out.append(a, s);
            try collectSnippets(a, src, s.body, out);
        },
        // A snippet at a component use is content for a slot (JF7), not one of the template.
        .element => |el| if (!scopem.isComponentTag(el.tag.text(src))) try collectSnippets(a, src, el.kids, out),
        .render => |x| if (x.fallback) |f| try collectSnippets(a, src, f, out),
        .if_ => |x| {
            for (x.arms) |arm| try collectSnippets(a, src, arm.body, out);
            if (x.else_) |el| try collectSnippets(a, src, el, out);
        },
        .each => |x| {
            try collectSnippets(a, src, x.body, out);
            if (x.else_) |el| try collectSnippets(a, src, el, out);
        },
        .key => |x| try collectSnippets(a, src, x.body, out),
        .match_ => |x| for (x.cases) |cs| try collectSnippets(a, src, cs.body, out),
        else => {},
    };
}

/// Compile one `.boink` source. Errors are in `diag`.
pub fn compile(a: Allocator, src: []const u8, opts: Options, diag: *Diag) E!Output {
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = diag, .schema = opts.schema };
    const file = try ps.parseFile();
    try checkMods(opts.schema, a, src, file.nodes, .{}, diag);
    try checkHoleFree(opts.schema, a, src, file.nodes, diag);
    try checkConstPlace(src, file.nodes, diag);
    try checkScriptUrls(opts.schema, a, src, file.nodes, diag);
    try checkRefusedAttrs(opts.schema, src, file.nodes, diag);
    try checkValueEvents(opts.schema, a, src, file.nodes, diag);
    var g: Gen = .{ .a = a, .src = src, .opts = opts, .diag = diag };
    var infos: std.ArrayList(parse.ScriptInfo) = .empty;
    var private: ?usize = null;
    for (file.scripts, 0..) |s, k| {
        try infos.append(a, try parse.scanScript(a, src, s.body));
        if (!s.module) {
            private = k;
            g.model = s.model;
            g.component = s.component;
        }
    }
    const pk = private orelse if (opts.route != null) blk: {
        // A route file with no `<script>`: no state, no script names.
        g.component = true;
        break :blk null;
    } else return diag.report(0, "NO MODEL", "There is no `<script lang=\"roc\">` with the model type `Model`.", .{});
    const empty_info: parse.ScriptInfo = .{ .imports = &.{}, .aliases = &.{}, .names = &.{}, .first_line = 0, .copy = .{ .start = 0, .end = 0 } };
    const pinfo = if (pk) |k| infos.items[k] else empty_info;
    const pstart: u32 = if (pk) |k| file.scripts[k].body.start else 0;
    if (opts.route) |r| try routeScript(&g, r, file.scripts, pk);
    g.aliases = pinfo.aliases;
    if (pk) |k| g.script_text = src[file.scripts[k].body.start..file.scripts[k].body.end];
    if (pk != null) try g.scanFns(pinfo.copy, file.scripts, false);
    for (file.scripts, infos.items) |s, inf| if (s.module) try g.scanFns(inf.copy, file.scripts, true);
    for (pinfo.aliases) |al| {
        if (std.mem.eql(u8, al.name, g.model)) {
            g.fields = (try parse.recordFields(a, al.body)) orelse return diag.report(pstart, "MODEL", "`{s}` is not a record type.", .{g.model});
            break;
        }
    } else if (!g.component) return diag.report(pstart, "NO MODEL", "`<script>` has no type alias `{s} : {{ ... }}`.", .{g.model});
    var route_fns: RouteFns = .{};
    if (opts.route) |r| route_fns = try routeNames(&g, r, file.scripts, infos.items);
    // A component's `Binds` (CB1) is optional: without it, no bindable prop.
    // A field is a local of the generated code (`count = boink_m.count`): it must not be one of its names.
    for (g.fields) |fl| if (g.isReserved(fl.name) or std.mem.startsWith(u8, fl.name, "boink_")) return diag.report(pstart, "NAME CLASH", "The field `{s}` of `{s}` is a name of the generated code: rename the field.", .{ fl.name, g.model });
    if (g.component) for (pinfo.aliases) |al| if (std.mem.eql(u8, al.name, "Props")) {
        g.props = (try parse.recordFields(a, al.body)) orelse return diag.report(pstart, "PROPS", "`Props` is not a record type.", .{});
        for (g.props) |p| if (g.isField(p.name)) return diag.report(pstart, "NAME CLASH", "`{s}` is a field of `{s}` and of `Props`: rename one.", .{ p.name, g.model });
        // A prop is a local of the generated code too (PM1: `model` is a name of it).
        for (g.props) |p| {
            if (g.isReserved(p.name)) return diag.report(g.fieldPos(p.name), "NAME CLASH", "The prop `{s}` is a name of the generated code ({s}): rename the prop, for example `{s}_value`.", .{ p.name, Gen.reservedRole(p.name), p.name });
            if (std.mem.startsWith(u8, p.name, "boink_")) return diag.report(g.fieldPos(p.name), "NAME CLASH", "Names starting with `boink_` are for the generated code: rename the prop.", .{});
        }
    };
    // Name clashes (4.4).
    var script_names: std.ArrayList([]const u8) = .empty;
    var module_script_names: std.ArrayList([]const u8) = .empty;
    for (file.scripts, infos.items) |s, inf| for (inf.names) |n| try (if (s.module) &module_script_names else &script_names).append(a, n.text(src));
    g.script_names = script_names.items;
    g.script_module_names = module_script_names.items;
    for (infos.items) |inf| for (inf.names) |n| {
        const name = n.text(src);
        if (g.isField(name)) return diag.report(n.start, "NAME CLASH", "`{s}` is a field of `{s}` and a definition in `<script>`: rename one.", .{ name, g.model });
        if (g.isProp(name)) return diag.report(n.start, "NAME CLASH", "`{s}` is a prop and a definition in `<script>`: rename one.", .{name});
        if (g.isReserved(name)) return diag.report(n.start, "NAME CLASH", "`{s}` is a name of the generated code: rename it.", .{name});
        if (std.mem.startsWith(u8, name, "boink_")) return diag.report(n.start, "NAME CLASH", "Names starting with `boink_` are for the generated code.", .{});
    };
    g.arg_names = try argNames(a, src, opts.module, file.scripts, infos.items);
    var imported: std.ArrayList([]const u8) = .empty;
    for (g.arg_names.exposed) |x| try imported.append(a, x.name);
    for (infos.items) |inf| for (inf.imports) |line| if (embedName(line)) |n| try imported.append(a, n);
    g.imported = imported.items;
    var snippets: std.ArrayList(*const parse.Snippet) = .empty;
    try collectSnippets(a, src, file.nodes, &snippets);
    for (snippets.items, 0..) |s, i| for (snippets.items[0..i]) |t| {
        if (std.mem.eql(u8, s.name.text(src), t.name.text(src))) return diag.report(s.name.start, "SNIPPET", "A second snippet `{s}` (the first is at {f}).", .{ s.name.text(src), diag.loc(t.name.start) });
    };
    g.snippets = snippets.items;
    if (g.component) g.own_slots = (try scopem.componentSlotsAs(a, src, opts.comps, opts.route != null)) orelse &.{};
    if (opts.route) |r| try routeSlots(&g, r);
    // One root node (snippet definitions aside).
    var roots: std.ArrayList(*const parse.Node) = .empty;
    for (file.nodes) |*n| {
        if (n.* == .text and Gen.isWs(n.text.text(src))) continue;
        if (n.* == .snippet) continue;
        try roots.append(a, n);
    }
    if (roots.items.len != 1) return diag.report(if (roots.items.len > 1) nodeStart(roots.items[1].*) else 0, "ONE ROOT", "The markup must have one root element (version 1).", .{});
    const root_nodes = try a.alloc(parse.Node, 1);
    root_nodes[0] = roots.items[0].*;
    g.tree = file.nodes;
    try g.analyse(root_nodes);
    g.each_counter = 0;
    g.match_counter = 0;
    const lowered = try g.lower(root_nodes, false);
    if (lowered.len != 1) return diag.report(nodeStart(root_nodes[0]), "ONE ROOT", "The markup must have one root element (version 1).", .{});
    try g.formChecks(file.nodes);
    // A template name (item, index, constant, key, snippet parameter) that a script also defines.
    for (g.names.items) |np| for (infos.items) |inf| for (inf.names) |n| {
        if (std.mem.eql(u8, n.text(src), np.name)) return diag.report(np.pos, "NAME CLASH", "`{s}` is a name in the template and a definition in `<script>` ({f}): rename one.", .{ np.name, diag.loc(n.start) });
    };
    if (opts.explain != .none) {
        // `scope.componentsUsed`, which a language server reads, has every component lowered.
        const uses = try scopem.componentsUsed(a, src, file.nodes);
        for (g.comp_tags.items) |tag| {
            for (uses) |u| {
                if (std.mem.eql(u8, u.name, tag)) break;
            } else return diag.report(0, "SCOPE CHECK", "boink: the component `{s}` was lowered, but scope.componentsUsed misses it. This is a boink bug: please report it.", .{tag});
        }
    }
    var out = try g.emit(lowered[0], file.scripts, infos.items);
    out.route = route_fns;
    return out;
}

/// The slots of a route file (RT2): a layout renders the pages below it with
/// `{@render children()}`, once; a page has no slots.
fn routeSlots(g: *Gen, r: Route) E!void {
    switch (r.role) {
        .page => if (g.own_slots.len > 0) {
            const sl = g.own_slots[0];
            return g.diag.report(sl.at, "PAGE", "`{s}` is not a snippet of this page, and a page has no slots: only a layout renders the pages below it, with `{{@render children()}}`.", .{sl.name});
        },
        .layout => {
            for (g.own_slots) |sl| if (!std.mem.eql(u8, sl.name, scopem.default_slot) or sl.params > 0)
                return g.diag.report(sl.at, "LAYOUT", "A layout has one slot, the pages below it: `{{@render children()}}`. `{s}` is not a snippet of this layout.", .{sl.name});
            if (g.own_slots.len == 0) return g.diag.report(0, "LAYOUT", "A layout renders the pages below it with `{{@render children()}}`: this one has none, so no page would show.", .{});
        },
    }
}

/// `src` has the word `w` (a name with no letter, digit or `_` on either side).
fn namesWord(src: []const u8, w: []const u8) bool {
    var from: usize = 0;
    while (std.mem.indexOfPos(u8, src, from, w)) |at| {
        from = at + 1;
        const before = at > 0 and (std.ascii.isAlphanumeric(src[at - 1]) or src[at - 1] == '_' or src[at - 1] == '.');
        const end = at + w.len;
        const after = end < src.len and (std.ascii.isAlphanumeric(src[end]) or src[end] == '_');
        if (!before and !after) return true;
    }
    return false;
}

/// The error title of a route file's own rules: `PAGE` or `LAYOUT`.
fn routeTitle(r: Route) []const u8 {
    return switch (r.role) {
        .page => "PAGE",
        .layout => "LAYOUT",
    };
}

/// A route file (RT2) compiles as a component: its `<script>` is not marked `component` and
/// its state is `Model` (no `model=`), which the router binds field by field.
fn routeScript(g: *Gen, r: Route, scripts: []const parse.Script, pk: ?usize) E!void {
    g.component = true;
    g.model = "Model";
    const k = pk orelse return;
    const s = scripts[k];
    const w = r.word();
    if (s.component) return g.diag.report(s.body.start, routeTitle(r), "A {s} is not marked `component`: remove it from the `<script>`. Its state is its `Model`, which the router binds field by field.", .{w});
    if (!std.mem.eql(u8, s.model, "Model")) return g.diag.report(s.body.start, routeTitle(r), "A {s}'s state is the type `Model`: remove `model=\"{s}\"` and name the type `Model`.", .{ w, s.model });
}

/// The names of a route file (RT2), after its `Model` fields: the bindable props are those
/// fields and the state of each ancestor layout; the value props are `params` (when the
/// segments have parameters), `route` and `nav`. A clash among them is NAME CLASH. Its
/// `<script module>` gives `init` (needed with a `Model`, refused without) and `guard`.
fn routeNames(g: *Gen, r: Route, scripts: []const parse.Script, infos: []const parse.ScriptInfo) E!RouteFns {
    const a = g.a;
    const w = r.word();
    const title = routeTitle(r);
    var pstart: u32 = 0;
    var has_model = false;
    for (scripts, infos) |s, inf| if (!s.module) {
        pstart = s.body.start;
        for (inf.aliases) |al| {
            if (std.mem.eql(u8, al.name, "Model")) has_model = true;
            if (std.mem.eql(u8, al.name, "Binds")) return g.diag.report(s.body.start, title, "`Binds` in a {s}: its state is its `Model`, which the router binds field by field, and the state of each layout above it is a name here. It has no other bindable props.", .{w});
            if (std.mem.eql(u8, al.name, "Props")) return g.diag.report(s.body.start, title, "`Props` in a {s}: its props are {s}`route` and `nav`, which the router gives.", .{ w, if (r.params.len > 0) "`params`, " else "" });
        }
    };
    // The value props the router gives.
    var props: std.ArrayList(parse.Field) = .empty;
    if (r.params.len > 0) try props.append(a, .{ .name = "params", .ty = r.params });
    try props.append(a, .{ .name = "route", .ty = "Route" });
    try props.append(a, .{ .name = "nav", .ty = "Router.Nav" });
    const what = struct {
        fn of(name: []const u8) []const u8 {
            if (std.mem.eql(u8, name, "params")) return "the parameters of its route (`params`)";
            if (std.mem.eql(u8, name, "route")) return "the current route (`route : Route`)";
            return "the navigation state (`nav : Router.Nav`)";
        }
    };
    for (g.fields) |fl| {
        for (props.items) |p| if (std.mem.eql(u8, fl.name, p.name))
            return g.diag.report(g.fieldPos(fl.name), "NAME CLASH", "`{s}` is a field of `Model` and the name of {s}, which the router gives every {s}: rename the field.", .{ fl.name, what.of(p.name), w });
        for (r.layouts) |l| if (std.mem.eql(u8, fl.name, l.name))
            return g.diag.report(g.fieldPos(fl.name), "NAME CLASH", "`{s}` is a field of `Model` and the state of the layout `{s}` above this {s}: rename the field.", .{ fl.name, l.module, w });
    }
    // The ancestor layouts' states: bindable props of their `Model` types.
    var fields: std.ArrayList(parse.Field) = .empty;
    try fields.appendSlice(a, g.fields);
    for (r.layouts, 0..) |l, i| {
        for (r.layouts[0..i]) |m| if (std.mem.eql(u8, m.name, l.name))
            return g.diag.report(pstart, "NAME CLASH", "Two layouts above this {s} have the state name `{s}` (`{s}` and `{s}`): rename the directory of one.", .{ w, l.name, m.module, l.module });
        for (props.items) |p| if (std.mem.eql(u8, l.name, p.name))
            return g.diag.report(pstart, "NAME CLASH", "The layout `{s}` above this {s} has the state name `{s}`, the name of {s}: rename its directory.", .{ l.module, w, l.name, what.of(p.name) });
        if (lex.isKeyword(l.name) or g.isReserved(l.name) or std.mem.startsWith(u8, l.name, "boink_"))
            return g.diag.report(pstart, "NAME CLASH", "The layout `{s}` above this {s} has the state name `{s}`, which is a Roc keyword or a name of the generated code: rename its directory.", .{ l.module, w, l.name });
        try fields.append(a, .{ .name = l.name, .ty = try std.fmt.allocPrint(a, "{s}.Model", .{l.module}) });
        try g.addImport(try std.fmt.allocPrint(a, "import {s}", .{l.module}));
    }
    g.fields = fields.items;
    g.props = props.items;
    // The types of `route` and `nav`, which a route file names with no import of its own:
    // `Route` (the app's, RT3) and `core.Router`, imported when its text names them.
    var wanted: std.ArrayList([2][]const u8) = .empty;
    try wanted.appendSlice(a, &.{ .{ "Route", "import Route" }, .{ "Router", "import core.Router" } });
    // The app types of `params` (RT3), which its type names whether the text does or not.
    for (r.types) |t| try wanted.append(a, .{ "", try std.fmt.allocPrint(a, "import {s}", .{t}) });
    for (wanted.items) |m| {
        if (m[0].len > 0 and !namesWord(g.src, m[0])) continue;
        var mine = false;
        for (infos) |inf| for (inf.imports) |im| {
            if (std.mem.eql(u8, im, m[1]) or std.mem.startsWith(u8, im, try std.fmt.allocPrint(a, "{s} ", .{m[1]}))) mine = true;
        };
        if (!mine) try g.addImport(m[1]);
    }
    // `init` and `guard` are members of the module, for the router: in `<script module>`.
    var fns: RouteFns = .{ .model = has_model };
    var init_at: ?u32 = null;
    for (scripts, infos) |s, inf| for (inf.names) |n| {
        const name = n.text(g.src);
        const is_init = std.mem.eql(u8, name, "init");
        if (!is_init and !std.mem.eql(u8, name, "guard")) continue;
        if (!s.module) return g.diag.report(n.start, title, "`{s}` goes in the `<script module>` of a {s}: the router calls it from outside, as `Module.{s}`.", .{ name, w, name });
        if (is_init) {
            fns.init = true;
            init_at = n.start;
        } else fns.guard = true;
    };
    const root = r.role == .layout and r.layouts.len == 0;
    // A layout's state lives as long as the app: only the root's `init` gets something (the
    // flags after the URL and the history index); a page's `init` gets its parameters.
    const from: []const u8 = if (root) "Str" else if (r.role == .page and r.params.len > 0) r.params else "{}";
    if (has_model and !fns.init) return g.diag.report(pstart, title, "A {s} with a `Model` has `init` in its `<script module>`, which makes its state: `init : {s} -> Model`.", .{ w, from });
    if (!has_model) if (init_at) |p| return g.diag.report(p, title, "`init` makes the state of a {s}, and this one has no `Model`: remove `init`, or declare `Model : {{ ... }}` in its `<script>`.", .{w});
    return fns;
}

fn nodeStart(n: parse.Node) u32 {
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

/// `s` as a JSON string.
fn jsonStr(a: Allocator, o: *std.ArrayList(u8), s: []const u8) !void {
    try o.append(a, '"');
    for (s) |ch| switch (ch) {
        '"' => try o.appendSlice(a, "\\\""),
        '\\' => try o.appendSlice(a, "\\\\"),
        '\n' => try o.appendSlice(a, "\\n"),
        '\t' => try o.appendSlice(a, "\\t"),
        0...8, 11...31 => try o.print(a, "\\u{x:0>4}", .{ch}),
        else => try o.append(a, ch),
    };
    try o.append(a, '"');
}

fn testFns(a: Allocator, d: *Diag, src: []const u8) !Gen {
    d.* = .{ .gpa = a, .file = "T.boink", .src = src };
    var g: Gen = .{ .a = a, .src = src, .opts = .{ .file = "T.boink", .module = "T" }, .diag = d };
    const info = try parse.scanScript(a, src, .{ .start = 0, .end = @intCast(src.len) });
    g.aliases = info.aliases;
    try g.scanFns(info.copy, &.{.{ .module = false, .component = false, .model = "Model", .body = .{ .start = 0, .end = @intCast(src.len) } }}, false);
    return g;
}

/// `name p1 | p2`: the paths that the function reads under each parameter (`*`: whole), or
/// `name -why` when it is not followed.
fn testReads(a: Allocator, g: *Gen, o: *std.ArrayList(u8)) !void {
    for (g.fns) |*f| {
        try o.print(a, "{s}", .{f.name});
        if (f.why.len > 0) try o.print(a, " -{s}", .{f.why});
        for (if (f.why.len > 0) f.params[0..0] else f.params, 0..) |_, k| {
            if (k > 0) try o.appendSlice(a, " |");
            for ((try g.paramReads(f, k)).paths) |q| try o.print(a, " {s}", .{if (q.len == 0) "*" else try std.mem.join(a, ".", q)});
        }
        try o.append(a, '\n');
    }
}

test "script functions (DS1): the types of an annotation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_]struct { []const u8, ?[]const u8 }{
        .{ "Model -> U64", "Model" },
        .{ "\n\tStr,\n\tList(Todo) -> { a : Str, b : U64 }", "Str;List(Todo)" },
        .{ "(Model -> Str), Model -> Str", "(Model -> Str);Model" },
        .{ "{ todos : List(Todo), .. } -> U64", "{ todos : List(Todo), .. }" },
        .{ "{ todos : List(Todo), # all\n\tn : U64 }, Str -> U64", "?;Str" },
        .{ "U64", "" },
        .{ "Model => {}", null },
        .{ "(Model => {}), Model -> U64", "(Model => {});Model" },
        .{ "Model, (", "" },
    };
    for (cases) |c| {
        const tys = try Gen.annTypes(a, c[0]);
        try std.testing.expectEqual(c[1] == null, tys == null);
        var o: std.ArrayList(u8) = .empty;
        for (tys orelse continue, 0..) |t, k| try o.print(a, "{s}{s}", .{ if (k == 0) "" else ";", t orelse "?" });
        try std.testing.expectEqualStrings(c[1].?, o.items);
    }
}

test "script functions (DS1): the extent of a definition, by column 0" {
    const Want = enum { def, annotation, other, body };
    const cases = [_]struct { []const u8, Want }{
        .{ "left = |m| m.a", .def },             .{ "left=|m| m.a", .def },
        .{ "left : Model -> U64", .annotation }, .{ "go! = |m| m.a", .def },
        .{ "Todo : { id : U64 }", .other },      .{ "Pair(a, b) : (a, b)", .other },
        .{ "Bag := [A]", .other },               .{ "Bag :: [A]", .other },
        .{ "expect left(m) == 1", .other },      .{ "import core.Ctx", .other },
        .{ "else m.filter", .body },             .{ ".concat(m.filter)", .body },
        .{ "}", .body },                         .{ "", .body },
        .{ "\tx = m.a", .body },                 .{ "Str.inspect(m)", .body },
        .{ "Ok(x) => m.a", .body },              .{ "a == m.b", .body },
        .{ "a!= m.b", .body },                   .{ "x => m.a", .body },
        .{ "# x = 1", .body },                   .{ "Ok(", .body },
    };
    for (cases) |c| try std.testing.expectEqualStrings(@tagName(c[1]), @tagName(Gen.col0(c[0], 0, c[0].len)));
}

test "script functions (DS1): parameter forms, types, names that are not followed" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\import X exposing [
        \\  imported,
        \\]
        \\
        \\Todo : { title : Str, done : Bool }
        \\
        \\Model : { todos : List(Todo), draft : Str, filter : Str }
        \\
        \\plain = |m| m.draft
        \\fields = |{ draft, filter: f, .. }| draft.concat(f)
        \\commas = |{
        \\  draft,
        \\  filter,
        \\  ..,
        \\}| draft.concat(filter)
        \\open = |{ draft, .. }| draft
        \\rest = |{ draft, ..r }| draft
        \\named = |{ draft, .. as r }| draft
        \\nested = |{ draft: (d, _), .. }| d
        \\tuple = |(m, n)| m.draft
        \\ignored = |_, { draft: _d, filter, .. }| filter
        \\two = |a, b| a.draft.concat(b.filter)
        \\
        \\annotated : Model -> U64
        \\# A comment.
        \\
        \\annotated = |m| m.todos.count_if(|t| t.done)
        \\
        \\other : Model -> U64
        \\unannotated = |m| m.todos.count_if(|t| t.done)
        \\
        \\count : Model, Str -> U64
        \\count = |m| m.todos.count_if(|t| t.done)
        \\
        \\pattern : Model -> U64
        \\pattern = |{ todos, .. }| todos.count_if(|t| t.done)
        \\
        \\effect : Model => Str
        \\effect = |m| m.draft
        \\run! = |m| m.draft
        \\value = 3
        \\free = plain
        \\twice = |m| m.draft
        \\twice = |m| m.filter
        \\imported = |m| m.draft
        \\text = |m|
        \\  \\ ${m.draft}
        \\
        \\cut = |m| {
        \\  x = m.draft
        \\y = m.filter
        \\}
        \\
    ;
    var d: Diag = undefined;
    var g = try testFns(a, &d, src);
    var o: std.ArrayList(u8) = .empty;
    try testReads(a, &g, &o);
    try std.testing.expectEqualStrings(
        \\plain draft
        \\fields draft filter
        \\commas draft filter
        \\open draft
        \\rest *
        \\named *
        \\nested *
        \\tuple *
        \\ignored * | filter
        \\two draft | filter
        \\annotated todos.done
        \\unannotated todos
        \\count todos
        \\pattern todos.done
        \\effect -an effect
        \\run! -an effect
        \\value -not a lambda
        \\free -not a lambda
        \\twice -can be defined twice
        \\twice -can be defined twice
        \\imported -an imported name
        \\text -multi-line string
        \\cut -does not lex
        \\y -does not lex
        \\
    , o.items);
}

test "script functions (DS1): a name defined two times, a chain of calls" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const twice = [_][]const u8{
        "left = |m| m.a\n\tleft = |x| x.b\n",
        "left = |m| m.a\n\nleft\n\t= |m| m.b\n",
        "  left = |m| m.b\nleft = |m| m.a\n",
        "left = |m| m.a\n{ left, other } = r\n",
        "left = |m| m.a\n(left, other) = r\n",
        "left = |m| m.a\nt =\n\t\\\\ x\n\tleft = |x| x.b\n",
    };
    for (twice) |src| {
        var d: Diag = undefined;
        const g = try testFns(a, &d, src);
        try std.testing.expectEqualStrings("left", g.fns[0].name);
        try std.testing.expectEqualStrings("can be defined twice", g.fns[0].why);
    }
    const once = [_][]const u8{
        // Not definitions: a comment, a comparison, a label, an argument.
        "# exposing left, left = 3\nleft = |m| m.a\nf = |left2| if left2 == left(3) { left: 1 } else r\n",
        "# import X exposing [left]\nleft = |m| m.a\n",
    };
    for (once) |src| {
        var d: Diag = undefined;
        const g = try testFns(a, &d, src);
        try std.testing.expectEqualStrings("", g.fns[0].why);
    }
    // Each function of the chain calls the one before it two times: one path at each level,
    // not 2, 4, 8, ... (the list is checked at each level, so a fault stops at the second).
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, "f0 = |m| m.a\n");
    for (1..25) |k| try o.print(a, "f{d} = |m| f{d}(m).concat(f{d}(m))\n", .{ k, k - 1, k - 1 });
    var d: Diag = undefined;
    var g = try testFns(a, &d, o.items);
    for (g.fns) |*f| try std.testing.expectEqual(@as(usize, 1), (try g.paramReads(f, 0)).paths.len);
    // A path below another one is in it, and past `max_paths` the parameter is whole.
    o = .empty;
    try o.appendSlice(a, "p = |m| m.a.concat(m.a.b)\nq = |m| [m.x0");
    for (1..65) |k| try o.print(a, ", m.x{d}", .{k});
    try o.appendSlice(a, "]\n");
    g = try testFns(a, &d, o.items);
    try std.testing.expectEqual(@as(usize, 1), (try g.paramReads(&g.fns[0], 0)).paths.len);
    try std.testing.expectEqual(@as(usize, 0), (try g.paramReads(&g.fns[1], 0)).paths[0].len);
}

test "modifier checks moved from the parser (D1): the same titles, texts and places" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { n : I64, c : Bool }\n</script>\n";
    const Case = struct { body: []const u8, title: []const u8, text: []const u8, at: []const u8 };
    const cases = [_]Case{
        .{ .body = "<main><b onclick|quiet={|_| n = 1}>x</b></main>", .title = "QUIET IS GONE", .text = "`|quiet` is gone", .at = "|quiet" },
        .{ .body = "<main><b onclick|a|b={|_| n = 1}>x</b></main>", .title = "MODIFIER", .text = "Unknown modifier `|a`: the modifiers of a handler are `|shape`, `|full`, `|prevent`, `|stop`, `|capture` and `|lock`.", .at = "|a|b" },
        .{ .body = "<main><b class:x|shape={c}>x</b></main>", .title = "MODIFIER", .text = "Only a handler (`on...`) takes a mode modifier.", .at = "class:x" },
        .{ .body = "<main><b on:click|full=\"y\">x</b></main>", .title = "MODIFIER", .text = "Only a handler (`on...`) takes a mode modifier.", .at = "on:click" },
        // The first in source order, inside a block, before the checks of the model.
        .{ .body = "<main>{#if c}<b onclick|x={|_| n = 1}>x</b>{/if}<b onclick|y={|_| n = 1}>y</b></main>", .title = "MODIFIER", .text = "Unknown modifier `|x`: the modifiers of a handler are `|shape`, `|full`, `|prevent`, `|stop`, `|capture` and `|lock`.", .at = "|x" },
    };
    for (cases) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, c.body });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M" }, &d));
        try std.testing.expectEqual(@as(usize, 1), d.items.items.len);
        const m = d.items.items[0];
        try std.testing.expectEqualStrings(c.title, m.title);
        try std.testing.expect(std.mem.startsWith(u8, m.body, c.text));
        try std.testing.expectEqual(std.mem.indexOf(u8, src, c.at).?, m.pos);
    }
    // Valid modes give the handler mode; a plain `xlink:href` passes.
    const ok = try std.mem.concat(a, u8, &.{ head, "<main><b onclick|shape={|_| n = 1} xlink:href=\"#a\">x</b><i onclick|full={|_| n = 2}>y</i></main>" });
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = ok };
    const out = try compile(a, ok, .{ .file = "M.boink", .module = "M", .explain = .text }, &d);
    try std.testing.expect(std.mem.indexOf(u8, out.explain, "click|shape") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.explain, "click|full") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "xlink:href") != null);
}

test "handler modifiers (JF4): the words, the target check, mode bits 32 and 64, op `n` 4 and 8" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { n : I64, c : Bool, s : Str }\n</script>\n";
    // html honors both modifiers (its hosts: runtime.js and the Blitz router).
    const honors = schemam.html;
    const Case = struct { sc: *const Schema = &honors, body: []const u8, text: []const u8, at: []const u8 };
    const cases = [_]Case{
        // The words come before the target check, so every target gives the same text.
        .{ .body = "<main><b onclick|shape|full={|_| n = 1}>x</b></main>", .text = "`onclick|shape|full`: a handler takes one mode modifier, `|shape` or `|full`.", .at = "|full" },
        .{ .sc = &schemam.html, .body = "<main><b onclick|full|prevent|shape={|_| n = 1}>x</b></main>", .text = "`onclick|full|prevent|shape`: a handler takes one mode modifier, `|shape` or `|full`.", .at = "|shape" },
        .{ .body = "<main><b onclick|stop|stop={|_| n = 1}>x</b></main>", .text = "`onclick|stop|stop`: `|stop` is written twice.", .at = "|stop={" },
        .{ .sc = &schemam.html, .body = "<main><b onclick|prevent|shape|prevent={|_| n = 1}>x</b></main>", .text = "`onclick|prevent|shape|prevent`: `|prevent` is written twice.", .at = "|prevent={" },
        .{ .body = "<main><b onclick|prevnt={|_| n = 1}>x</b></main>", .text = "Unknown modifier `|prevnt`: the modifiers of a handler are `|shape`, `|full`, `|prevent`, `|stop`, `|capture` and `|lock`. Did you mean `|prevent`?", .at = "|prevnt" },
        .{ .sc = &schemam.dvui, .body = "<window><button onclick|prevnt={|_| n = 1}>x</button></window>", .text = "Unknown modifier `|prevnt`", .at = "|prevnt" },
        .{ .body = "<main><b class:x|prevent={c}>x</b></main>", .text = "Only a handler (`on...`) takes `|prevent`.", .at = "class:x" },
        .{ .body = "<main><input bind:value|stop={s} /></main>", .text = "Only a handler (`on...`) takes `|stop`.", .at = "bind:value" },
        .{ .body = "<main><b class:x|shape={c}>x</b></main>", .text = "Only a handler (`on...`) takes a mode modifier.", .at = "class:x" },
        .{ .body = "<main><boink:window event=\"keydown\" on|prevent={|e| s = e} /></main>", .text = "`on|prevent`: the handler of a subscription takes no `|prevent`, `|stop`, `|capture` or `|lock`. For a key, `Html.keyboard` has its own `prevent`.", .at = "|prevent" },
        .{ .body = "<main><boink:every ms=\"10\" on|shape|stop={|_| n = n + 1} /></main>", .text = "`on|shape|stop`: the handler of a subscription takes no `|prevent`, `|stop`, `|capture` or `|lock`.", .at = "|stop" },
        // The target check: dvui for good, macos `|prevent` for good (it honors `|stop`).
        .{ .sc = &schemam.dvui, .body = "<window><button onclick|prevent={|_| n = 1}>x</button></window>", .text = "`onclick|prevent`: the dvui target cannot honor `|prevent`: its host sends an event to one handler and has no default action to prevent. Remove `|prevent`.", .at = "|prevent" },
        .{ .sc = &schemam.dvui, .body = "<window><button onclick|stop={|_| n = 1}>x</button></window>", .text = "`onclick|stop`: the dvui target cannot honor `|stop`: its host sends an event to one handler only. Remove `|stop`.", .at = "|stop" },
        .{ .sc = &schemam.macos, .body = "<vstack><button onclick|prevent={|_| n = 1}>x</button></vstack>", .text = "`onclick|prevent`: `|prevent` goes only on `onwheel` and `oncontextmenu`: the AppKit controls do their action before the event gets to the handler, so there is no default action to prevent; only `onwheel` (no scroll) and `oncontextmenu` (no menu) have one. Remove `|prevent`.", .at = "|prevent" },
        // EV5: macOS `|prevent` goes on `onwheel` and `oncontextmenu` only; `|capture` and `|lock` on `onpointerdown` on both.
        .{ .sc = &schemam.macos, .body = "<vstack><box onpointerdown|prevent={|_| n = 1}>x</box></vstack>", .text = "`onpointerdown|prevent`: `|prevent` goes only on `onwheel` and `oncontextmenu`:", .at = "|prevent" },
        .{ .sc = &schemam.macos, .body = "<vstack><box onpointerup|lock={|_| n = 1}>x</box></vstack>", .text = "`onpointerup|lock`: `|lock` goes only on `onpointerdown`:", .at = "|lock" },
        .{ .sc = &schemam.dvui, .body = "<window><column onclick|capture={|_| n = 1}>x</column></window>", .text = "`onclick|capture`: `|capture` goes only on `onpointerdown`:", .at = "|capture" },
        .{ .sc = &schemam.dvui, .body = "<window><column onwheel|prevent={|_| n = 1}>x</column></window>", .text = "`onwheel|prevent`: the dvui target cannot honor `|prevent`:", .at = "|prevent" },
    };
    for (cases) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, c.body });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M", .schema = c.sc }, &d));
        const m = d.items.items[0];
        if (!std.mem.eql(u8, "MODIFIER", m.title) or !std.mem.startsWith(u8, m.body, c.text)) {
            std.debug.print("{s}: got {s}: {s}\n", .{ c.body, m.title, m.body });
            return error.TestUnexpectedResult;
        }
        try std.testing.expectEqual(std.mem.indexOf(u8, src, c.at).?, m.pos);
    }
    // Accepted where the target honors them: mode bits 32 and 64 in the view, op `n` 4 and 8;
    // in any order with a mode word; the explain text names them.
    const ok = head ++ "<main><b onclick|prevent={|_| n = 1}>a</b><i onclick|stop={|_| n = 2}>b</i><s onclick|shape|prevent|stop={|_| n = 3}>c</s><u onclick|stop|full|prevent={|_| n = 4}>d</u><em onclick={|_| n = 5}>e</em><q onclick|prevent|stop={|_, ctx| ctx.log!(\"q\"); n = 6}>f</q></main>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = ok };
    const out = try compile(a, ok, .{ .file = "M.boink", .module = "M", .schema = &honors, .explain = .text }, &d);
    for ([_][]const u8{
        "boink_on(\"click\", 32, 0)",
        "boink_on(\"click\", 64, 1)",
        "boink_on(\"click\", 100, 2)",
        "boink_on(\"click\", 96, 3)",
        "boink_on(\"click\", 0, 4)",
        "{ c: 20, n: 4, a: \"click\", b: \"1\", i: 0, j: 0 }",
        "{ c: 20, n: 8, a: \"click\", b: \"1\", i: 1, j: 0 }",
        "{ c: 24, n: 12, a: \"click\", b: \"1\", i: 2, j: 0 }",
        "{ c: 20, n: 12, a: \"click\", b: \"1\", i: 3, j: 0 }",
        "{ c: 20, n: 0, a: \"click\", b: \"1\", i: 4, j: 0 }",
        // A handler with a `Ctx` (`With`): the same bits.
        "boink_on_with(\"click\", 96, 0)",
        "{ c: 20, n: 12, a: \"click\", b: \"1\", i: 0, j: 1 }",
    }) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    for ([_][]const u8{ "click, no list, prevent", "click, no list, stop", "click|shape, prevent, stop", "click|full, prevent, stop" }) |n|
        if (std.mem.indexOf(u8, out.explain, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.explain });
            return error.TestUnexpectedResult;
        };
    // macos honors `|stop` (its host already sends an event to the nearest handler only):
    // mode bit 64 in the view, op `n` 8; `|shape|stop` too. `|prevent` stays refused (above).
    {
        const mac = head ++ "<vstack><button onclick|stop={|_| n = 1}>a</button><button onclick|shape|stop={|_| n = 2}>b</button></vstack>";
        var dm: Diag = .{ .gpa = a, .file = "M.boink", .src = mac };
        const mo = try compile(a, mac, .{ .file = "M.boink", .module = "M", .schema = &schemam.macos }, &dm);
        for ([_][]const u8{
            "boink_on(\"click\", 64, 0)",
            "boink_on(\"click\", 68, 1)",
            "{ c: 20, n: 8, a: \"click\", b: \"1\", i: 0, j: 0 }",
            "{ c: 24, n: 8, a: \"click\", b: \"1\", i: 1, j: 0 }",
        }) |n| if (std.mem.indexOf(u8, mo.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, mo.roc });
            return error.TestUnexpectedResult;
        };
    }
    // In a component the `modes` of the binds a handler writes mask its write modes, not the
    // modifiers (CB1); mode 0 needs no mask. In an await part too.
    const comp = "<script lang=\"roc\" component>\nimport core.Io\nBinds : { n : I64, q : Str }\n\nlook! : Str, Io({}) => Try(Str, [Canceled])\nlook! = |q, _io| Ok(q)\n</script>\n<div><b onclick|prevent={|_| n = 1}>a</b><i onclick|shape|stop={|_| n = 2}>b</i><em onclick={|_| n = 3}>c</em>{#await |io| look!(q, io) then got}<p onclick|prevent|stop={|_| q = got}>{got}</p>{/await}</div>";
    var dc: Diag = .{ .gpa = a, .file = "C.boink", .src = comp };
    const co = try compile(a, comp, .{ .file = "C.boink", .module = "C", .schema = &honors }, &dc);
    for ([_][]const u8{
        "boink_on(boink_step, boink_props, \"click n\", 32, 0)",
        "boink_on(boink_step, boink_props, \"click n\", U16.bitwise_or(U8.bitwise_and(4, boink_props.n.modes).to_u16(), 64), 1)",
        "boink_on(boink_step, boink_props, \"click n\", 0, 2)",
        "On(\"click q\", 96, Pure(|boink_m, boink_env, boink_d, boink_ev| boink_acts_p0(",
        "boink_modes = |boink_props, boink_i|\n\tmatch boink_i {\n\t\t1 => boink_props.n.modes\n\t\t_ => 7\n\t}",
        "code: if (boink_code >= 20) 20 + U8.bitwise_and(boink_code - 20, boink_modes(boink_props, boink_o.i)) else boink_code",
        "{ c: 20, n: 4, a: \"click n\", b: \"\", i: 0, j: 0 }",
        "{ c: 24, n: 8, a: \"click n\", b: \"\", i: 1, j: 0 }",
    }) |n| if (std.mem.indexOf(u8, co.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, co.roc });
        return error.TestUnexpectedResult;
    };
}

test "SCRIPT URL (JU1): every row of hostlib/test/urls.txt as a literal attribute" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { n : I64 }\n</script>\n<main><a ";
    var lines = std.mem.tokenizeScalar(u8, urls.table, '\n');
    var counts = [_]usize{ 0, 0, 0 }; // refused URLs, refused handler names, kept
    while (lines.next()) |line| {
        if (line[0] == '#') continue;
        var f = std.mem.splitScalar(u8, line, ' ');
        const want = f.next().?;
        // `refuse-in` and `keep-in`: SVG animation values, not checked until SA1.
        if (!std.mem.eql(u8, want, "refuse") and !std.mem.eql(u8, want, "keep")) continue;
        const name = f.next().?;
        var buf: [256]u8 = undefined;
        const value = std.Uri.percentDecodeBackwards(&buf, f.next() orelse "");
        // The value written so that boink's decoding gives it back byte for byte.
        var text: std.ArrayList(u8) = .empty;
        for (value) |c| switch (c) {
            0...0x1f, 0x7f, '"', '&', '<', '{', '}' => try text.print(a, "&#x{X};", .{c}),
            else => try text.append(a, c),
        };
        const src = try std.fmt.allocPrint(a, "{s}{s}=\"{s}\">x</a></main>", .{ head, name, text.items });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        const failed = if (compile(a, src, .{ .file = "M.boink", .module = "M" }, &d)) |_| false else |e| switch (e) {
            error.Reported => true,
            else => return e,
        };
        var script_url = false;
        for (d.items.items) |m| if (std.mem.eql(u8, m.title, "SCRIPT URL")) {
            script_url = true;
        };
        std.testing.expect(if (std.mem.eql(u8, want, "keep"))
            !script_url
        else if (urls.isHandler(name))
            failed and !script_url // a handler name with text: its own error (EVENT CASE, ...)
        else
            failed and script_url and d.items.items.len == 1 and d.items.items[0].pos == head.len) catch |e| {
            std.debug.print("line: {s}\n{s}\n", .{ line, d.out.items });
            return e;
        };
        counts[if (std.mem.eql(u8, want, "keep")) 2 else if (urls.isHandler(name)) 1 else 0] += 1;
    }
    try std.testing.expect(counts[0] > 30 and counts[1] > 5 and counts[2] > 40);
}

test "SCRIPT URL (JU1): every literal is reported, a mixed value by its static start, not a hole or a component" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { u : Str }\n</script>\n";
    const bad = try std.mem.concat(a, u8, &.{ head, "<main><a href=\"javascript:go()\">a</a><form action=\"java&#x9;script:x\"></form><a href=\"javascript:{u}\">b</a></main>" });
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = bad };
    try std.testing.expectError(error.Reported, compile(a, bad, .{ .file = "M.boink", .module = "M" }, &d));
    try std.testing.expectEqual(@as(usize, 3), d.items.items.len);
    for (d.items.items) |m| try std.testing.expectEqualStrings("SCRIPT URL", m.title);
    try std.testing.expectEqualStrings("`href=\"javascript:go()\"`: the web runtime drops a `javascript:` URL in `href`, so this attribute does nothing. Use a handler, `onclick={|_| ...}`.", d.items.items[0].body);
    try std.testing.expect(std.mem.startsWith(u8, d.items.items[2].body, "`href=\"javascript:{u}\"`"));
    // A hole value, a static start that is not yet the scheme, another attribute: no error.
    const ok = try std.mem.concat(a, u8, &.{ head, "<main><a href={u}>a</a><a href=\"java{u}\">b</a><a title=\"javascript:x\">c</a></main>" });
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = ok };
    _ = try compile(a, ok, .{ .file = "M.boink", .module = "M" }, &d2);
    // Another schema without `script_urls`: no error.
    var sc = schemam.html;
    sc.script_urls = .keep;
    const lit = try std.mem.concat(a, u8, &.{ head, "<main><a href=\"javascript:go()\">a</a></main>" });
    var d3: Diag = .{ .gpa = a, .file = "M.boink", .src = lit };
    _ = try compile(a, lit, .{ .file = "M.boink", .module = "M", .schema = &sc }, &d3);
}

test "Blitz target (NV1b): port, a literal select multiple and size over 1 are refused; the web is not" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { u : Str, b : Bool }\n</script>\n";
    const bad = [_]struct { body: []const u8, title: []const u8, text: []const u8 }{
        .{ .body = "<main><boink:port name=\"p\" on={|e| u = e} /></main>", .title = "SUBSCRIPTION", .text = "`name` of `<boink:port>` is `boink.nav`, not `p`." },
        .{ .body = "<main><select multiple><option>a</option></select></main>", .title = "REFUSED ATTRIBUTE", .text = "`<select multiple>`: Blitz draws" },
        .{ .body = "<main><select size=\"3\"></select></main>", .title = "REFUSED ATTRIBUTE", .text = "`<select size>`: Blitz draws" },
        .{ .body = "<main>{#if b}<select multiple=\"multiple\"></select>{/if}</main>", .title = "REFUSED ATTRIBUTE", .text = "`<select multiple>`" },
    };
    for (bad) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, c.body });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &schemam.blitz }, &d));
        try std.testing.expectEqualStrings(c.title, d.items.items[0].title);
        try std.testing.expect(std.mem.startsWith(u8, d.items.items[0].body, c.text));
        // The web takes the same template.
        var dw: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        _ = try compile(a, src, .{ .file = "M.boink", .module = "M" }, &dw);
    }
    // A hole, `size` of 1, a `size` that is not a number, and another element: no error.
    const ok = try std.mem.concat(a, u8, &.{ head, "<main><select multiple={b} size=\"1\"></select><select size=\"x\"></select><input size=\"20\" multiple /><boink:every ms=\"10\" on={|_| b = !b} /></main>" });
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = ok };
    _ = try compile(a, ok, .{ .file = "M.boink", .module = "M", .schema = &schemam.blitz }, &d2);
}

test "directives from the schema (D2): an unknown prefix is an error at its place" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { n : I64, c : Bool }\n</script>\n";
    const Case = struct { body: []const u8, text: []const u8, at: []const u8 };
    const cases = [_]Case{
        .{ .body = "<main><b class=\"a\" fade:in={n}>x</b></main>", .text = "`fade:in`: there is no directive `fade:`. The directives are `bind:`, `class:`, `style:`, `transition:`, `in:`, `out:`", .at = "fade:in" },
        .{ .body = "<main><b on:click=\"y\">x</b></main>", .text = "`on:click`: there is no directive `on:`.", .at = "on:click" },
        .{ .body = "<main>{#if c}<b :odd=\"1\">x</b>{/if}<b in:fade>y</b></main>", .text = "`:odd`: there is no directive `:`.", .at = ":odd" },
    };
    for (cases) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, c.body });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M" }, &d));
        const m = d.items.items[0];
        try std.testing.expectEqualStrings("UNKNOWN DIRECTIVE", m.title);
        try std.testing.expect(std.mem.startsWith(u8, m.body, c.text));
        try std.testing.expectEqual(std.mem.indexOf(u8, src, c.at).?, m.pos);
        // Every directive of the schema is in the list (by name: the list can grow).
        if (std.mem.indexOf(u8, c.text, "The directives are") != null) for (schemam.html.directives) |x| {
            try std.testing.expect(std.mem.indexOf(u8, m.body, try std.fmt.allocPrint(a, "`{s}:`", .{x.prefix})) != null);
        };
    }
    // The pass prefixes stay plain attributes.
    const ok = try std.mem.concat(a, u8, &.{ head, "<main><svg xmlns:x=\"y\"><use xlink:href=\"#a\" xml:lang=\"en\" /></svg></main>" });
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = ok };
    const out = try compile(a, ok, .{ .file = "M.boink", .module = "M" }, &d);
    for ([_][]const u8{ "xmlns:x", "xlink:href", "xml:lang" }) |n| try std.testing.expect(std.mem.indexOf(u8, out.roc, n) != null);
}

test "upstream map (PL1): map lines, comments and the header name the plugin's source" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // A plugin's output: line 1 copied from Post.md line 1; lines 2 to 6 from Post.md lines
    // 12 to 16, two columns to the right (the plugin dropped a `> ` prefix).
    const src = "<script lang=\"roc\">\nModel : { on : Bool, n : I64 }\n</script>\n<main>{n + 1}\n<input type=\"checkbox\" bind:checked={on} />\n</main>";
    var up_text: std.ArrayList(u8) = .empty;
    try up_text.appendSlice(a, "# source Post.md\n");
    var line: u32 = 1;
    var it = std.mem.splitScalar(u8, src, '\n');
    while (it.next()) |l| : (line += 1) {
        if (line == 1) try up_text.print(a, "1 1 1 1 {d}\n", .{l.len}) else try up_text.print(a, "{d} 1 {d} 3 {d}\n", .{ line, line + 10, l.len });
    }
    const up = (try srcmap.parse(a, up_text.items)).?;
    var d: Diag = .{ .gpa = a, .file = "Post.boink", .src = src };
    const out = try compile(a, src, .{ .file = "Post.boink", .module = "Post", .upstream = &up }, &d);
    try std.testing.expect(std.mem.startsWith(u8, out.map, "# source Post.md\n"));
    // `n + 1` at Post.boink 4:8 is Post.md 14:10.
    const m = (try srcmap.parse(a, out.map)).?;
    var found = false;
    for (m.runs) |r| if (r.src_line == 14 and r.src_col == 10 and r.len == 5) {
        found = true;
    };
    try std.testing.expect(found);
    for (m.runs) |r| try std.testing.expect(r.src_line == 2 or r.src_line >= 12);
    // The comment above the code boink wrote for `bind:checked` (the hole `on`: Post.boink
    // 5:38 is Post.md 15:40).
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "# Post.md:15:40 bind:checked") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "Post.boink:5") == null);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "<script lang=\"roc\">, Post.md:12 (verbatim)") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "Do not edit: edit Post.md.") != null);
    // Without the upstream map: the template.
    var d2: Diag = .{ .gpa = a, .file = "Post.boink", .src = src };
    const plain = try compile(a, src, .{ .file = "Post.boink", .module = "Post" }, &d2);
    try std.testing.expect(std.mem.startsWith(u8, plain.map, "# source Post.boink\n"));
    try std.testing.expect(std.mem.indexOf(u8, plain.roc, "# Post.boink:5:38 bind:checked") != null);
    // `boink explain` through the map (PL1b): each row at Post.md, in text and in JSON.
    var d3: Diag = .{ .gpa = a, .file = "Post.boink", .src = src };
    const ex = try compile(a, src, .{ .file = "Post.boink", .module = "Post", .upstream = &up, .explain = .text }, &d3);
    try std.testing.expect(std.mem.indexOf(u8, ex.explain, "Post.md:14:10  hole  text  reads n\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, ex.explain, "Post.md:15:40  hole  bind:checked  reads on\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, ex.explain, "Post.boink:") == null);
    var d4: Diag = .{ .gpa = a, .file = "Post.boink", .src = src };
    const exj = try compile(a, src, .{ .file = "Post.boink", .module = "Post", .upstream = &up, .explain = .json }, &d4);
    try std.testing.expect(std.mem.indexOf(u8, exj.explain, "{\"file\": \"Post.md\", \"line\": 14, \"col\": 10, \"kind\": \"hole\"") != null);
}

test "static directives (D3): the call in the view and the op list, the modifiers, the import, the map" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nModel : { c : Bool }\nslow = { duration: 300 }\n</script>\n<main>{#if c}<p transition:css in:css|global={{ duration: 200 }} out:fade|local|global={slow}>x</p>{/if}</main>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .explain = .text }, &d);
    const want = [_][]const u8{
        "Anim.transition(Anim.css({}))",
        "Anim.intro(Anim.css({ duration: 200 }).global())",
        "Anim.outro(Anim.fade(slow).global())",
        "boink_static_spec(Anim.transition(Anim.css({})))",
        "boink_static_spec(Anim.intro(Anim.css({ duration: 200 }).global()))",
        "boink_static_spec(Anim.outro(Anim.fade(slow).global()))",
        "\nimport html.Anim\n",
        "Static(boink_n, boink_v) => { c: 10, n: 0, a: boink_n, b: boink_v, i: 0, j: 0 }",
    };
    for (want) |w| if (std.mem.indexOf(u8, out.roc, w) == null) {
        std.debug.print("missing: {s}\n", .{w});
        return error.TestUnexpectedResult;
    };
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, out.roc, "Anim.intro("));
    try std.testing.expect(std.mem.indexOf(u8, out.explain, "static  in:css|global = Anim.intro(Anim.css({ duration: 200 }).global()) (html.Anim)  reads nothing") != null);
    // The map: `Anim.fade` (where roc puts "does not exist") maps to `fade`, length 4,
    // in the view and in the op list.
    const col_fade = std.mem.indexOf(u8, src, "fade|").? - std.mem.lastIndexOfScalar(u8, src[0..std.mem.indexOf(u8, src, "fade|").?], '\n').?;
    const entry = try std.fmt.allocPrint(a, " 5 {d} 4\n", .{col_fade});
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, out.map, entry));
    // No directive: no helper, no import.
    const plain = "<script lang=\"roc\">\nModel : { c : Bool }\n</script>\n<main><p>x</p></main>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = plain };
    const o2 = try compile(a, plain, .{ .file = "M.boink", .module = "M" }, &d2);
    try std.testing.expect(std.mem.indexOf(u8, o2.roc, "boink_static_spec") == null and std.mem.indexOf(u8, o2.roc, "html.Anim") == null);
}

test "static directives (D3): the errors, at their places" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { n : I64, c : Bool, xs : List(I64) }\n</script>\n";
    const Case = struct { body: []const u8, title: []const u8, text: []const u8, at: []const u8 };
    const cases = [_]Case{
        .{ .body = "<main><p in:css={{ duration: n }}>x</p></main>", .title = "DIRECTIVE", .text = "`in:css` takes a constant; it cannot read `n`", .at = "n }}" },
        .{ .body = "<main>{#each xs as x (x)}<p out:css={x}>y</p>{/each}</main>", .title = "DIRECTIVE", .text = "`out:css` takes a constant; it cannot read `x`", .at = "x}>y" },
        .{ .body = "<main><p in:css={model}>x</p></main>", .title = "DIRECTIVE", .text = "`in:css` takes a constant; it cannot read `model`", .at = "model}" },
        .{ .body = "<main><p in:css|glbal>x</p></main>", .title = "MODIFIER", .text = "Unknown modifier `|glbal`: the modifiers of `in:` are `|local`, `|global` and `|always`.", .at = "|glbal" },
        .{ .body = "<main><p transition:css|global|quiet>x</p></main>", .title = "MODIFIER", .text = "Unknown modifier `|quiet`: the modifiers of `transition:`", .at = "|quiet" },
        .{ .body = "<main><p in:>x</p></main>", .title = "DIRECTIVE", .text = "`in:` needs a kind: `in:name`.", .at = "in:" },
        .{ .body = "<main><p in:css=\"fast\">x</p></main>", .title = "DIRECTIVE", .text = "`in:css` takes its options in braces", .at = "in:css" },
        .{ .body = "<main><Counter bind:n=n /></main>", .title = "COMPONENT", .text = "`bind:n` on a component takes a path in braces: `bind:n={path}`.", .at = "bind:n" },
        // D5: `animate:` only on the root element of a keyed each item.
        .{ .body = "<main><p animate:flip>x</p></main>", .title = "PLACE", .text = "`animate:flip` goes only on the root element of a keyed `{#each}` item", .at = "animate:flip" },
        .{ .body = "<main>{#each xs as x}<p animate:flip>y</p>{/each}</main>", .title = "PLACE", .text = "`animate:flip` goes only", .at = "animate:flip" },
        .{ .body = "<main>{#each xs as x (x)}<p><b animate:flip>y</b></p>{/each}</main>", .title = "PLACE", .text = "`animate:flip` goes only", .at = "animate:flip" },
        .{ .body = "<main>{#each xs as x (x)}<p>y</p><p animate:flip>z</p>{/each}</main>", .title = "PLACE", .text = "`animate:flip` goes only", .at = "animate:flip" },
        .{ .body = "<main>{#each xs as x (x)}{#if c}<p animate:flip>y</p>{/if}{/each}</main>", .title = "PLACE", .text = "`animate:flip` goes only", .at = "animate:flip" },
        .{ .body = "<main>{#each xs as x (x)}<p>y</p>{:else}<p animate:flip>z</p>{/each}</main>", .title = "PLACE", .text = "`animate:flip` goes only", .at = "animate:flip" },
        .{ .body = "<main>{#each xs as x (x)}<p animate:flip|global>y</p>{/each}</main>", .title = "MODIFIER", .text = "Unknown modifier `|global`: the modifiers of `animate:` are `|always`.", .at = "|global" },
    };
    for (cases) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, c.body });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M" }, &d));
        const m = d.items.items[0];
        std.testing.expectEqualStrings(c.title, m.title) catch |e| {
            std.debug.print("case {s}: {s}\n", .{ c.body, m.body });
            return e;
        };
        try std.testing.expect(std.mem.startsWith(u8, m.body, c.text));
        try std.testing.expectEqual(std.mem.indexOf(u8, src, c.at).?, m.pos);
    }
}

test "static directives (E5): the arg's search order: <script>, import, qualified, the schema" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nimport Spin exposing [twirl, Kind]\nModel : { c : Bool, xs : List(Str) }\nspin = |{}| Anim.fade({})\nfade = |o| Anim.fly(o)\n</script>\n<script module lang=\"roc\">\nwobble = |{}| Anim.flip({})\n</script>\n" ++
        "<main>{#if c}<p in:spin out:Spin.spin transition:fade|global={{ y: 2 }}>x</p><b in:twirl out:fly>y</b>{/if}{#each xs as x (x)}<i animate:wobble>{x}</i>{/each}</main>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .explain = .text }, &d);
    for ([_][]const u8{
        // A `<script>` name; it shadows the built-in `fade`.
        "boink_static_spec(Anim.intro(spin({})))",
        "boink_static_spec(Anim.transition(fade({ y: 2 }).global()))",
        // Qualified, an import's exposed name, a `<script module>` name, the schema.
        "boink_static_spec(Anim.outro(Spin.spin({})))",
        "boink_static_spec(Anim.intro(twirl({})))",
        "boink_static_spec(Anim.animate(M.wobble({})))",
        "boink_static_spec(Anim.outro(Anim.fly({})))",
        "\nimport Spin exposing [twirl, Kind]\n",
        "\nimport html.Anim\n",
    }) |w| if (std.mem.indexOf(u8, out.roc, w) == null) {
        std.debug.print("missing: {s}\n", .{w});
        return error.TestUnexpectedResult;
    };
    // `boink explain` says where each name came from.
    for ([_][]const u8{
        "in:spin = Anim.intro(spin({})) (<script>)",
        "transition:fade|global = Anim.transition(fade({ y: 2 }).global()) (<script>)",
        "out:Spin.spin = Anim.outro(Spin.spin({})) (qualified)",
        "in:twirl = Anim.intro(twirl({})) (import Spin)",
        "animate:wobble = Anim.animate(M.wobble({})) (<script module>)",
        "out:fly = Anim.outro(Anim.fly({})) (html.Anim)",
    }) |w| if (std.mem.indexOf(u8, out.explain, w) == null) {
        std.debug.print("explain lacks: {s}\n{s}\n", .{ w, out.explain });
        return error.TestUnexpectedResult;
    };
    // The map has one entry at the arg for each form (roc's "does not exist" points there).
    const col = std.mem.indexOf(u8, src, "Spin.spin").? - std.mem.lastIndexOfScalar(u8, src[0..std.mem.indexOf(u8, src, "Spin.spin").?], '\n').?;
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, out.map, try std.fmt.allocPrint(a, " {d} 9\n", .{col})));
    // The value rule does not change: a user kind's value reads no template name.
    const bad = "<script lang=\"roc\">\nModel : { n : I64, c : Bool }\nspin = |o| Anim.fade(o)\n</script>\n<main><p in:spin={{ duration: n }}>x</p></main>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = bad };
    try std.testing.expectError(error.Reported, compile(a, bad, .{ .file = "M.boink", .module = "M" }, &d2));
    try std.testing.expect(std.mem.startsWith(u8, d2.items.items[0].body, "`in:spin` takes a constant; it cannot read `n`"));
    // `exposedNames`: lower-case names only, each with its line.
    var ex: std.ArrayList(Exposed) = .empty;
    try exposedNames(a, "import html.Html exposing [ attr_of,el , Html]", &ex);
    try std.testing.expectEqual(@as(usize, 2), ex.items.len);
    try std.testing.expectEqualStrings("el", ex.items[1].name);
    try std.testing.expectEqualStrings("import html.Html", ex.items[1].from);
}

test "static directives (E5): no animation engine: `in:` is an error with the no-engine hint" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // A target with no engine (as macOS until T18): DVUI has one since E8.
    const bare: schemam.Schema = comptime schemam.resolve(.{ .name = "bare", .include = &.{"core"} });
    const src = "<script lang=\"roc\">\nModel : { c : Bool }\n</script>\n<window>{#if c}<label in:fade>x</label>{/if}</window>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &bare }, &d));
    const m = d.items.items[0];
    try std.testing.expectEqualStrings("UNKNOWN DIRECTIVE", m.title);
    try std.testing.expectEqual(std.mem.indexOf(u8, src, "in:fade").?, m.pos);
    try std.testing.expect(std.mem.endsWith(u8, m.body, " The bare target has no animation engine: `in:` is an animation directive of the html target (html.Anim), docs/ANIMATION_ENGINES.md 6."));
    // An unknown prefix that no target has: no hint.
    const src2 = "<script lang=\"roc\">\nModel : { c : Bool }\n</script>\n<window><label zap:fade>x</label></window>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = src2 };
    try std.testing.expectError(error.Reported, compile(a, src2, .{ .file = "M.boink", .module = "M", .schema = &bare }, &d2));
    try std.testing.expect(std.mem.indexOf(u8, d2.items.items[0].body, "engine") == null);
    // A target with an engine gives no hint, also for a prefix that it does not have.
    var d3: Diag = .{ .gpa = a, .file = "M.boink", .src = src2 };
    try std.testing.expectError(error.Reported, compile(a, src2, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d3));
    try std.testing.expect(std.mem.indexOf(u8, d3.items.items[0].body, "engine") == null);
}

test "static directives (E8): the dvui target lowers `in:`, `out:` and `animate:` with dvui.Tween" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nModel : { c : Bool, xs : List(Str) }\n</script>\n<window>{#if c}<label in:fade out:fly|global={{ y: 20 }}>x</label>{/if}<column>{#each xs as x (x)}<row animate:flip><label>{x}</label></row>{/each}</column></window>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "\nimport dvui.Tween\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "Tween.intro(Tween.fade({}))") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "Tween.outro(Tween.fly({ y: 20 }).global())") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "Tween.animate(Tween.flip({}))") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "Anim.") == null);
}

test "static directives (D3): another schema gives other calls, args and methods" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const other: schemam.Schema = comptime schemam.resolve(.{
        .name = "other",
        .directives = &.{.{ .prefix = "fx", .form = .static, .call = "Fx.attach", .arg = "Fx.kinds.{arg}!", .module = "ui.Fx", .mods = &.{.{ .name = "slow", .method = "slower" }} }},
    });
    const src = "<script lang=\"roc\">\nModel : { c : Bool }\n</script>\n<main><p fx:wobble|slow>x</p></main>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &other }, &d);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "Fx.attach(Fx.kinds.wobble!({}).slower())") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "\nimport ui.Fx\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "Anim") == null);
}

test "directives from the schema (D2): another schema gives other prefixes, holes, binds and void elements" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const other: Schema = comptime schemam.resolve(.{
        .name = "test",
        .void_elements = &.{"frob"},
        .holes = .{ .attr = 21, .live = 22, .flag = 23 },
        .flag_attrs = &.{"lit"},
        .live_value = &.{.{ .tag = "field", .attr = "text" }},
        .bind = &.{.{ .name = "text", .hole = 31, .event = "keyup" }},
        .directives = &.{
            .{ .prefix = "two", .form = .bind },
            .{ .prefix = "fx", .form = .hole, .hole = 20, .value = "boink_flag({value})" },
        },
    });
    const src = "<script lang=\"roc\">\nModel : { n : I64, c : Bool, s : Str }\n</script>\n<main><frob><b fx:glow={c} lit={c} title={s}>x</b><field text={s} two:text={s} /></main>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &other }, &d);
    for ([_][]const u8{ "Hole(20, \"glow\"", "Hole(23, \"lit\"", "Hole(21, \"title\"", "Hole(22, \"text\"", "Hole(31, \"text\"", "\"keyup\"" }) |n|
        if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
    // The html schema knows none of them: `fx:` is an unknown directive, `<frob>` needs its end tag.
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M" }, &d2));
    // A schema without `style` rejects `style:`; the bind message lists the schema's names.
    const s2 = "<script lang=\"roc\">\nModel : { s : Str }\n</script>\n<main><b two:value={s}>x</b></main>";
    var d3: Diag = .{ .gpa = a, .file = "M.boink", .src = s2 };
    try std.testing.expectError(error.Reported, compile(a, s2, .{ .file = "M.boink", .module = "M", .schema = &other }, &d3));
    try std.testing.expectEqualStrings("TWO", d3.items.items[0].title);
    try std.testing.expectEqualStrings("`two:value`: version 1 has `two:text`.", d3.items.items[0].body);
    const s3 = "<script lang=\"roc\">\nModel : { s : Str }\n</script>\n<main><b style:color={s}>x</b></main>";
    var d4: Diag = .{ .gpa = a, .file = "M.boink", .src = s3 };
    try std.testing.expectError(error.Reported, compile(a, s3, .{ .file = "M.boink", .module = "M", .schema = &other }, &d4));
    try std.testing.expectEqualStrings("UNKNOWN DIRECTIVE", d4.items.items[0].title);
}

test "bind and hole entries (16): the table by tag, the decode, the hole value, join; nothing fixed in gen" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // A DVUI-like schema: `bind:selected` (kind 12, `change`, `boink_str`), `bind:value` on
    // `slider` (`change`, an F64), and a joined hole directive under other names.
    const other: Schema = comptime schemam.resolve(.{
        .name = "test",
        .bind = &.{
            .{ .name = "value", .hole = 12, .event = "input" },
            .{ .name = "value", .tag = "slider", .hole = 12, .event = "change", .decode = "F64.from_str({ev}) ?? 0" },
            .{ .name = "selected", .hole = 12, .event = "change" },
        },
        .directives = &.{
            .{ .prefix = "bind", .form = .bind },
            .{ .prefix = "tok", .form = .hole, .hole = 40, .name = "tokens", .value = "if ({value}) \"{arg}-x\" else \"\"", .join = true },
        },
    });
    const src = "<script lang=\"roc\">\nModel : { f : F64, s : Str, t : Str, on : Bool }\n</script>\n<main><slider bind:value={f} /><select bind:selected={s} /><field bind:value={t} tokens=\"a\" tok:big={on} tok:wide={!on} /></main>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &other }, &d);
    for ([_][]const u8{
        "Hole(12, \"value\"",
        "Hole(12, \"selected\"",
        "boink_on(\"change\"",
        "boink_on(\"input\"",
        "{ ..$boink_m, f: F64.from_str(boink_bound) ?? 0 }",
        "{ ..$boink_m, s: boink_bound }",
        "{ ..$boink_m, t: boink_bound }",
        "boink_join([\"a\", if (on) \"big-x\" else \"\", if (!on) \"wide-x\" else \"\"])",
        "Hole(40, \"tokens\"",
    }) |n|
        if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
    // One joined hole: no `Static("tokens"`, one `tokens` hole in the view (and its op).
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "Static(\"tokens\"") == null);
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, out.roc, "Hole(40, \"tokens\""));
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "boink_flag") == null);
    // A name without an entry for the tag: the message lists the names of that element.
    const s2 = "<script lang=\"roc\">\nModel : { s : Str }\n</script>\n<main><slider bind:checked={s} /></main>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = s2 };
    try std.testing.expectError(error.Reported, compile(a, s2, .{ .file = "M.boink", .module = "M", .schema = &other }, &d2));
    try std.testing.expectEqualStrings("`bind:checked`: version 1 has `bind:value` and `bind:selected`.", d2.items.items[0].body);
    // The html schema: `class:` gives the joined `class` hole, `style:` a kind 14 hole.
    const s3 = "<script lang=\"roc\">\nModel : { on : Bool, c : Str }\n</script>\n<main><p class=\"a b\" class:on={on} style:color={c}>x</p><i class:on={on}>y</i></main>";
    var d3: Diag = .{ .gpa = a, .file = "M.boink", .src = s3 };
    const out3 = try compile(a, s3, .{ .file = "M.boink", .module = "M" }, &d3);
    for ([_][]const u8{ "boink_join([\"a b\", if (on) \"on\" else \"\"])", "boink_join([if (on) \"on\" else \"\"])", "Hole(14, \"color\"", "Hole(11, \"class\"" }) |n|
        if (std.mem.indexOf(u8, out3.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out3.roc });
            return error.TestUnexpectedResult;
        };
    // `class:x` without a value: the message gives the entry's doc.
    const s4 = "<script lang=\"roc\">\nModel : { on : Bool }\n</script>\n<main><p class:on>x</p></main>";
    var d4: Diag = .{ .gpa = a, .file = "M.boink", .src = s4 };
    try std.testing.expectError(error.Reported, compile(a, s4, .{ .file = "M.boink", .module = "M" }, &d4));
    try std.testing.expectEqualStrings("CLASS", d4.items.items[0].title);
    try std.testing.expectEqualStrings("`class:on` needs an expression in braces: `class:name={cond}`.", d4.items.items[0].body);
}

test "bind:group (16.9): the general fields `when`, `prop`, `attr`, `refuse`; `{attr}` static or a hole, mapped" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nSize := [S, M, L].{ is_eq : _ }\n\nTopping : { id : U64 }\n\nOrder : { id : U64, size : Str, extras : List(Str) }\n\nModel : { size : Str, shape : Size, fillings : List(Str), toppings : List(Topping), picked : List(U64), orders : List(Order), on : Bool }\n</script>\n";
    // 1. The hole (`prop` `checked`) and the handler of each form. A radio's decode does not
    // read the event text: no `boink_bound` line.
    const src = head ++ "<main><input type=\"radio\" value=\"s\" bind:group={size} /><input type=\"radio\" value=\"a&amp;b\" bind:group={size} />" ++
        "<input type=\"radio\" value={Size.M} bind:group={shape} /><input type=\"checkbox\" value=\"rice\" bind:group={fillings} />" ++
        "{#each toppings as t (t.id)}<input type=\"checkbox\" value={t.id} bind:group={picked} />{/each}" ++
        "{#each orders as o (o.id)}<li><input type=\"checkbox\" value=\"salt\" bind:group={o.extras} /><input type=\"radio\" value=\"\" bind:group={o.size} /></li>{/each}</main>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .explain = .text }, &d);
    for ([_][]const u8{
        "boink_flag(size == \"s\")",
        "boink_flag(size == \"a&b\")",
        "boink_flag(shape == Size.M)",
        "boink_flag(fillings.contains(\"rice\"))",
        "boink_flag(picked.contains(t.id))",
        "Hole(13, \"checked\"",
        "{ ..$boink_m, size: \"s\" }",
        "{ ..$boink_m, size: \"a&b\" }",
        "{ ..$boink_m, shape: Size.M }",
        // FM14: the list is in the document order of the group's checkboxes (`peers`).
        "fillings.drop_if(|boink_x| [\"rice\"].contains(boink_x)).concat([\"rice\"].keep_if(|boink_x| (boink_x == \"rice\" and boink_bound == \"true\") or (boink_x != \"rice\" and fillings.contains(boink_x))))",
        // 2. `value={t.id}`: the item, read by env, in the handler of a root field; the
        // options are the ids of the items of the `{#each}`.
        "|picked| picked.drop_if(|boink_x| boink_r1.join_map(|boink_o0| [boink_o0.id]).contains(boink_x)).concat(boink_r1.join_map(|boink_o0| [boink_o0.id]).keep_if(|boink_x| (boink_x == boink_r2.id and boink_bound == \"true\") or (boink_x != boink_r2.id and picked.contains(boink_x)))))",
        // 3. An item field: the write inside `boink_over_N`, its group the item's own.
        "|o| { ..o, extras: o.extras.drop_if(|boink_x| [\"salt\"].contains(boink_x)).concat([\"salt\"].keep_if(|boink_x| (boink_x == \"salt\" and boink_bound == \"true\") or (boink_x != \"salt\" and o.extras.contains(boink_x)))) })",
        "|o| { ..o, size: \"\" })",
    }) |n|
        if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
    try std.testing.expectEqual(@as(usize, 3), std.mem.count(u8, out.roc, "boink_bound = boink_ev"));
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "Hole(13, \"group\"") == null);
    // A static `value` stays a static attribute; a hole `value` is read by the entry only.
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "Static(\"value\", \"s\")") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "Hole(12, \"value\"") == null and std.mem.indexOf(u8, out.roc, "Hole(11, \"value\"") == null);
    // 4. The read sets: the hole of `value={t.id}` reads the path and the item.
    try std.testing.expect(std.mem.indexOf(u8, out.explain, "hole  bind:group  reads picked toppings.id\n") != null);
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, out.explain, "handler  bind:group (change), no list  writes size\n"));
    try std.testing.expect(std.mem.indexOf(u8, out.explain, "handler  bind:group (change), item  writes orders[].extras") != null);
    // 5. The line map: `Size.M`, `t` and the literal `"rice"` map to their place in the
    // hole and in the handler (`splice`, `subst`).
    for ([_]struct { at: []const u8, n: usize }{ .{ .at = "Size.M}", .n = 2 }, .{ .at = "t.id}", .n = 3 }, .{ .at = "\"rice\"", .n = 3 } }) |w| {
        const pos = std.mem.indexOf(u8, src, w.at).?;
        const lc = d.loc(@intCast(pos)).lc;
        const key = try std.fmt.allocPrint(a, " {d} {d} ", .{ lc.line, lc.col });
        var n: usize = 0;
        var lines = std.mem.splitScalar(u8, out.map, '\n');
        while (lines.next()) |l| {
            if (l.len == 0 or l[0] == '#') continue;
            const sp = std.mem.indexOfScalar(u8, l, ' ').?;
            const rest = l[sp..];
            const sp2 = std.mem.indexOfScalarPos(u8, rest, 1, ' ').?;
            if (std.mem.startsWith(u8, rest[sp2..], key)) n += 1;
        }
        if (n < w.n) {
            std.debug.print("{s}: {d} map entries at{s}, want {d}:\n{s}\n", .{ w.at, n, key, w.n, out.map });
            return error.TestUnexpectedResult;
        }
    }
    // 6. In a component: `value` reads a prop; the handler stays pure.
    const comp = "<script lang=\"roc\" component>\nBinds : { pick : Str }\n\nProps : { label : Str }\n</script>\n<p><input type=\"radio\" value={label} bind:group={pick} /></p>";
    var dc: Diag = .{ .gpa = a, .file = "C.boink", .src = comp };
    const outc = try compile(a, comp, .{ .file = "C.boink", .module = "C" }, &dc);
    for ([_][]const u8{ "label = (boink_props.label)(boink_m, boink_env, boink_d)\n\t\t\tboink_flag(pick == label)", "boink_r1 = (boink_props.label)($boink_m, boink_env, boink_d)", "(boink_props.pick.over)($boink_m, boink_env, boink_d, |_| boink_r1)" }) |n| if (std.mem.indexOf(u8, outc.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, outc.roc });
        return error.TestUnexpectedResult;
    };
    // 7. The errors, title `BIND`, each at its place; the refuse rows of each schema.
    const cases = [_]struct { body: []const u8, text: []const u8, at: []const u8, schema: *const Schema = &schemam.html }{
        .{ .body = "<input type=\"radio\" value=\"s\" bind:value={size} />", .text = "`bind:value` on `<input type=\"radio\">`: a radio picks one value of a group. Write `bind:group={p}` and a `value` on each radio of the group.", .at = "bind:value" },
        .{ .body = "<input type=\"radio\" value=\"s\" bind:checked={on} />", .text = "`bind:checked` on `<input type=\"radio\">`: a radio that becomes unchecked sends no event, so the path goes stale.", .at = "bind:checked" },
        .{ .body = "<input type=\"radio\" bind:group={size} />", .text = "`bind:group` needs `value` on this `<input type=\"radio\">`: static text (`value=\"s\"`) or one hole (`value={x}`).", .at = "bind:group" },
        .{ .body = "<input type=\"checkbox\" value bind:group={fillings} />", .text = "`bind:group` needs `value` on this `<input type=\"checkbox\">`", .at = "bind:group" },
        .{ .body = "<input type=\"checkbox\" value=\"a {size}\" bind:group={fillings} />", .text = "`bind:group`: `value` is static text or one hole, not text with holes.", .at = "bind:group" },
        .{ .body = "<input type=\"radio\" bind:group={size} value={ctx} />", .text = "Nothing is named `ctx` here", .at = "ctx}" },
        .{ .body = "<input type=\"radio\" bind:group={size} value={boink_bound} />", .text = "`boink_bound`: names starting with `boink_` are for the generated code", .at = "boink_bound}" },
        .{ .body = "<input value=\"s\" bind:group={size} />", .text = "`bind:group` is on `<input type=\"radio\">` and `<input type=\"checkbox\">`: this `<input>` has no static `type`.", .at = "bind:group" },
        .{ .body = "<input type={size} value=\"s\" bind:group={size} />", .text = "`bind:group` is on `<input type=\"radio\">` and `<input type=\"checkbox\">`: this `<input>` has no static `type`.", .at = "bind:group" },
        .{ .body = "<input type=\"text\" value=\"s\" bind:group={size} />", .text = "`bind:group` is on `<input type=\"radio\">` and `<input type=\"checkbox\">`, not on `type=\"text\"`.", .at = "bind:group" },
        .{ .body = "<select bind:group={size}></select>", .text = "`bind:group`: version 1 has `bind:value` and `bind:checked`. `bind:group` is on `<input type=\"radio\">` and `<input type=\"checkbox\">`.", .at = "bind:group" },
        .{ .body = "<window><checkbox bind:group={size}>s</checkbox></window>", .text = "`bind:group`: the dvui target has no radio or checkbox inputs with a `value`. For one choice of several, use `<radio_group bind:selected={p}>` or `<select bind:selected={p}>`; for each flag, `<checkbox bind:checked={p}>`.", .at = "bind:group", .schema = &schemam.dvui },
        .{ .body = "<vstack><checkbox bind:group={size} /></vstack>", .text = "`bind:group`: the macos target has no radio inputs. For one choice of several, use `<segmented bind:value={p}>` or `<dropdown bind:value={p}>`; for each flag, `<checkbox bind:checked={p}>`.", .at = "bind:group", .schema = &schemam.macos },
    };
    for (cases) |c| {
        const s3 = if (c.schema == &schemam.html) try std.mem.concat(a, u8, &.{ head, "<main>", c.body, "</main>" }) else try std.mem.concat(a, u8, &.{ head, c.body });
        var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = s3 };
        try std.testing.expectError(error.Reported, compile(a, s3, .{ .file = "M.boink", .module = "M", .schema = c.schema }, &d2));
        const m = d2.items.items[0];
        if (!std.mem.startsWith(u8, m.body, c.text)) {
            std.debug.print("got: {s}: {s}\n", .{ m.title, m.body });
            return error.TestUnexpectedResult;
        }
        try std.testing.expectEqual(std.mem.indexOf(u8, s3, c.at).?, m.pos);
    }
}

test "typed binds (FM10, 16.10): the field's declared type picks the conversion; BIND TYPE names the fix" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nPlan : [Free, Pro]\n\nAge : Bind.Entry(U8)\n\nModel : { n : U8, f : F64, s : Str, e : Bind.Entry(U8), age : Age, t : Try(I64, [Empty, Bad(Str)]), plan : Plan, plans : List(Plan), on : Bool, any : _ }\n</script>\n";
    // 1. The conversions: an entry (also through an alias and as the `Try` it stands for),
    // a range, typed options by place, `select multiple`, a `Str` select as text, a checkbox's
    // `onchange` as a `Bool`; a field whose type boink cannot read binds text.
    const body = "<main><input bind:value={e} /><input type=\"number\" bind:value={age} /><textarea bind:value={t}></textarea><input type=\"range\" bind:value={f} />" ++
        "<select bind:value={plan}><option value={Free}>F</option><option value=\"x\">X</option></select><select multiple bind:value={plans}><option value={Pro}>P</option></select>" ++
        "<select bind:value={s}><option>a</option></select><input type=\"checkbox\" onchange={|v| on = v} /><input type=\"number\" bind:value={any} /></main>";
    const src = try std.mem.concat(a, u8, &.{ head, body });
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M" }, &d);
    for ([_][]const u8{
        "import core.Bind",
        "Bind.entry_text(e)",
        "Bind.entry_text(age)",
        "Bind.entry_text(t)",
        "{ ..$boink_m, e: Bind.entry(boink_bound) }",
        "{ ..$boink_m, t: Bind.entry(boink_bound) }",
        "f.to_str()",
        "Bind.value(boink_bound, f)",
        "Bind.option_key([Free, \"x\"], plan)",
        "Bind.option_key([Free, \"x\"], Free)",
        "Bind.option(boink_bound, [Free, \"x\"], plan)",
        "Bind.options(boink_bound, [Pro])",
        "boink_flag(plans.contains(Pro))",
        "Hole(13, \"selected\"",
        "{ ..$boink_m, s: boink_bound }",
        "v = boink_ev == \"true\"",
        "{ ..$boink_m, any: boink_bound }",
    }) |n|
        if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
    // 2. The refused pairs, each at the bind's path, with the fix; the options that cannot be
    // keyed by place.
    const bad = [_]struct { body: []const u8, title: []const u8 = "BIND TYPE", text: []const u8 }{
        .{ .body = "<main><input bind:value={n} /></main>", .text = "`bind:value` of a `U8` field on a text-entry input: the input can hold \"\" or text that is no number" },
        .{ .body = "<main><textarea bind:value={plan}></textarea></main>", .text = "`bind:value` of a `Plan` field on a text-entry input: the input can hold text that is not a `Plan`. Declare the field `Bind.Entry(Plan)`" },
        .{ .body = "<main><input type=\"number\" bind:value={s} /></main>", .text = "`bind:value` of a `Str` field on `<input type=\"number\">`" },
        .{ .body = "<main><input type=\"range\" bind:value={s} /></main>", .text = "`bind:value` of a `Str` field on `<input type=\"range\">`: a range always gives a number." },
        .{ .body = "<main><input type=\"range\" bind:value={e} /></main>", .text = "`bind:value` of a `Bind.Entry(U8)` field on `<input type=\"range\">`" },
        .{ .body = "<main><input type=\"date\" bind:value={s} /></main>", .text = "`bind:value` of a `Str` field on `<input type=\"date\">`: the input gives \"\" or an ISO date. Declare the field `Bind.Entry(Date)`" },
        .{ .body = "<main><select bind:value={plans}><option value={Pro}>P</option></select></main>", .text = "`bind:value` of a `List(Plan)` field on a `<select>` without `multiple`" },
        .{ .body = "<main><select multiple bind:value={plan}><option value={Pro}>P</option></select></main>", .text = "`bind:value` of a `Plan` field on `<select multiple>`" },
        .{ .body = "<main><select multiple=\"multiple\" bind:value={s}><option>a</option></select></main>", .text = "`bind:value` of a `Str` field on `<select multiple>`" },
        .{ .body = "<main><select bind:value={plan}><option>P</option></select></main>", .text = "This `<option>` of a typed `bind:` has no `value`" },
        .{ .body = "<main><select bind:value={plan}>{#if on}<option value={Pro}>P</option>{/if}</select></main>", .text = "The options of a typed `bind:` are `<option>` elements" },
        .{ .body = "<main><select bind:value={plan}>{#each plans as p, i (Str.inspect(p))}<option value={p}>P</option>{/each}</select></main>", .text = "The options of a typed `bind:` are in an `{#each}` with an index" },
    };
    for (bad) |c| {
        const s = try std.mem.concat(a, u8, &.{ head, c.body });
        var dd: Diag = .{ .gpa = a, .file = "M.boink", .src = s };
        try std.testing.expectError(error.Reported, compile(a, s, .{ .file = "M.boink", .module = "M" }, &dd));
        try std.testing.expectEqualStrings(c.title, dd.items.items[0].title);
        if (!std.mem.startsWith(u8, dd.items.items[0].body, c.text)) {
            std.debug.print("got: {s}\n", .{dd.items.items[0].body});
            return error.TestUnexpectedResult;
        }
    }
    // 3. Options in an `{#each}` become a `join_map` over its list, the item the lambda's
    // parameter; nested eaches nest.
    const s3 = try std.mem.concat(a, u8, &.{ "<script lang=\"roc\">\nPlan : [Free, Pro]\n\nGroup : { name : Str, plans : List(Plan) }\n\nModel : { plan : Plan, groups : List(Group) }\n</script>\n", "<main><select bind:value={plan}><option value={Free}>F</option>{#each groups as g (g.name)}<optgroup>{#each g.plans as p (Str.inspect(p))}<option value={p}>P</option>{/each}</optgroup>{/each}</select></main>" });
    var d3: Diag = .{ .gpa = a, .file = "M.boink", .src = s3 };
    const out3 = try compile(a, s3, .{ .file = "M.boink", .module = "M" }, &d3);
    const list = "List.join([[Free], groups.join_map(|boink_o0| boink_o0.plans.join_map(|boink_o1| [boink_o1]))])";
    if (std.mem.indexOf(u8, out3.roc, list) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ list, out3.roc });
        return error.TestUnexpectedResult;
    }
    // 4. A form's draft (a nominal record of the script, the first argument of `Form`) binds by
    // the type of its field, as any field.
    const s4 = "<script lang=\"roc\">\nimport core.Form\nimport core.Bind\n\nDraft := { age : Bind.Entry(U8), name : Str }.{\n\tis_eq : _\n}\n\nModel : { f : Form(Draft, [Required]) }\n</script>\n<main><form><input bind:value={f.draft.age} /><input bind:value={f.draft.name} /></form><p>{Str.inspect(f.state)}</p></main>";
    var d4: Diag = .{ .gpa = a, .file = "M.boink", .src = s4 };
    const out4 = try compile(a, s4, .{ .file = "M.boink", .module = "M" }, &d4);
    for ([_][]const u8{ "Bind.entry_text(f.draft.age)", "Bind.entry(boink_bound)" }) |n|
        if (std.mem.indexOf(u8, out4.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out4.roc });
            return error.TestUnexpectedResult;
        };
}

test "handler parameter (4.5, boink 0.15.0): `|e|` binds the event data, `|_|` binds none, no implicit `event`" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { n : I64, s : Str, event : Str }\n\nf : Str -> Str\nf = |x| x\n</script>\n";
    // The name the handler gives is the one bound (`v = ev`); `|_|` binds nothing. `event` is
    // a field like any other (not a reserved name): a handler writes it.
    const src = head ++ "<main><input oninput={|v| s = v} /><input onchange={|_| n = n + 1} /><input onblur={|t| event = t} /><input bind:value={event} /></main>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M" }, &d);
    for ([_][]const u8{ "v = boink_ev\n", "{ ..$boink_m, s: v }", "t = boink_ev\n", "{ ..$boink_m, event: t }", "{ ..$boink_m, event: boink_bound }" }) |n|
        if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "event = boink_ev") == null);
    try std.testing.expectEqual(@as(usize, 3), std.mem.count(u8, out.roc, " = boink_ev\n"));
    // Errors: the title, the start of the text, and the place.
    const Case = struct { body: []const u8, title: []const u8, text: []const u8, at: []const u8 };
    const cases = [_]Case{
        // No parameter: at the attribute, with the start rewritten.
        .{ .body = "<main><b onclick={n = n + 1}>x</b></main>", .title = "HANDLER PARAMETER", .text = "`onclick` needs a parameter before its statements: write `onclick={|_| n = n + 1}`.", .at = "onclick" },
        .{ .body = "<main><input onkeydown|shape={if event == \"Enter\" { s = \"\" }} /></main>", .title = "HANDLER PARAMETER", .text = "`onkeydown|shape` needs a parameter before its statements: write `onkeydown|shape={|event| if event == \"Enter\" { s = \"\" }}`.", .at = "onkeydown" },
        .{ .body = "<main><boink:every ms=\"10\" on={s = event} /></main>", .title = "HANDLER PARAMETER", .text = "`on` needs a parameter before its statements: write `on={|event| s = event}`.", .at = "on=" },
        .{ .body = "<main><b onclick={|a, b, c| n = 1}>x</b></main>", .title = "HANDLER PARAMETER", .text = "A handler has the event's parameter, a name or `_`", .at = "|a" },
        // CTX1 (4.5.1): no implicit `ctx`; the hint gives the second parameter.
        .{ .body = "<main><b onclick={|_| ctx.log!(\"x\")}>x</b></main>", .title = "HANDLER PARAMETER", .text = "`ctx` is not bound: name the handler's `Ctx` as its second parameter, `{|_, ctx| ...}`", .at = "ctx." },
        .{ .body = "<main><b onclick={|e, e| n = 1}>x</b></main>", .title = "NAME CLASH", .text = "`e` is both parameters of this handler", .at = "e| n" },
        .{ .body = "<main><b onclick={|_, n| s = \"\"}>x</b></main>", .title = "NAME CLASH", .text = "`n` is the parameter of this handler and a field of `Model`", .at = "n| s" },
        // Shadowing (4.4): a field, a reserved name, a template name, a `<script>` name.
        .{ .body = "<main><b onclick={|n| s = \"\"}>x</b></main>", .title = "NAME CLASH", .text = "`n` is the parameter of this handler and a field of `Model` (M.boink:2:11)", .at = "n| s" },
        .{ .body = "<main><b onclick={|model| n = 1}>x</b></main>", .title = "NAME CLASH", .text = "`model` is the parameter of this handler and a name of the generated code (the model parameter of a handler): rename the parameter, for example `model_arg`.", .at = "model|" },
        .{ .body = "<main>{#key s as k}<b onclick={|k| n = 1}>x</b>{/key}</main>", .title = "NAME CLASH", .text = "`k` is the parameter of this handler and a name of the template (M.boink:7:18)", .at = "k| n" },
        .{ .body = "<main><b onclick={|boink_x| n = 1}>x</b></main>", .title = "NAME CLASH", .text = "Names starting with `boink_` are for the generated code", .at = "boink_x" },
        .{ .body = "<main><b onclick={|if| n = 1}>x</b></main>", .title = "HANDLER PARAMETER", .text = "`if` is a Roc keyword", .at = "if|" },
        .{ .body = "<main><b onclick={|f| n = 1}>x</b></main>", .title = "NAME CLASH", .text = "`f` is a name in the template and a definition in `<script>` (M.boink:4:1)", .at = "f| n" },
    };
    for (cases) |c| {
        const bad = try std.mem.concat(a, u8, &.{ head, c.body });
        var db: Diag = .{ .gpa = a, .file = "M.boink", .src = bad };
        try std.testing.expectError(error.Reported, compile(a, bad, .{ .file = "M.boink", .module = "M" }, &db));
        const m = db.items.items[0];
        if (!std.mem.eql(u8, c.title, m.title) or !std.mem.startsWith(u8, m.body, c.text)) {
            std.debug.print("got: {s}: {s}\n", .{ m.title, m.body });
            return error.TestUnexpectedResult;
        }
        try std.testing.expectEqual(std.mem.indexOf(u8, bad, c.at).?, m.pos);
    }
}

test "GN1: `m`, `env`, `d`, `ev` (`scope`, `props` in a component) read with no binding are RESERVED NAME; any binder makes them the user's names; `boink_` names are errors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { count : I64, rows : List(I64), s : Str }\n</script>\n";
    const comp = "<script lang=\"roc\" component>\nBinds : { count : I64 }\n</script>\n";
    const Bad = struct { head: []const u8, body: []const u8, title: []const u8, text: []const u8, at: []const u8 };
    const bad = [_]Bad{
        .{ .head = head, .body = "<p>{m.count}</p>", .title = "RESERVED NAME", .text = "`m` is not bound here: the model is `model`. Read the field as `count` (or `model.count`).", .at = "m.count" },
        .{ .head = head, .body = "<p>{m}</p>", .title = "RESERVED NAME", .text = "`m` is not bound here: the model is `model`, and a field is read by its name.", .at = "m}" },
        .{ .head = head, .body = "<p>{env.len()}</p>", .title = "RESERVED NAME", .text = "`env` is not bound here", .at = "env" },
        .{ .head = head, .body = "<p title={d}>x</p>", .title = "RESERVED NAME", .text = "`d` is not bound here", .at = "d}" },
        .{ .head = head, .body = "<b onclick={|_| s = ev}>x</b>", .title = "RESERVED NAME", .text = "`ev` is not bound here", .at = "ev}" },
        .{ .head = comp, .body = "<p>{scope}</p>", .title = "RESERVED NAME", .text = "`scope` is not bound here", .at = "scope" },
        .{ .head = comp, .body = "<p>{props}</p>", .title = "RESERVED NAME", .text = "`props` is not bound here", .at = "props" },
        .{ .head = head, .body = "<p>{boink_m.count}</p>", .title = "NAME CLASH", .text = "`boink_m`: names starting with `boink_` are for the generated code", .at = "boink_m" },
        .{ .head = head, .body = "<p>{rows.map(|boink_x| boink_x)}</p>", .title = "NAME CLASH", .text = "`boink_x`: names starting with `boink_`", .at = "boink_x|" },
        .{ .head = head, .body = "<b onclick={|_| s = boink_env}>x</b>", .title = "NAME CLASH", .text = "`boink_env`: names starting with `boink_`", .at = "boink_env" },
        .{ .head = head, .body = "{#snippet sn(boink_p)}<i>{boink_p}</i>{/snippet}<p>{@render sn(s)}</p>", .title = "NAME CLASH", .text = "Names starting with `boink_` are for the generated code: name the snippet parameter differently.", .at = "boink_p)" },
        .{ .head = "<script lang=\"roc\">\nModel : { boink_n : I64 }\n</script>\n", .body = "<p>x</p>", .title = "NAME CLASH", .text = "The field `boink_n` of `Model` is a name of the generated code", .at = "\nModel" },
    };
    for (bad) |c| {
        const src = try std.mem.concat(a, u8, &.{ c.head, c.body });
        var db: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        if (compile(a, src, .{ .file = "M.boink", .module = "M" }, &db)) |_| {
            std.debug.print("no error: {s}\n", .{c.body});
            return error.TestUnexpectedResult;
        } else |_| {}
        const m = db.items.items[0];
        if (!std.mem.eql(u8, c.title, m.title) or !std.mem.startsWith(u8, m.body, c.text)) {
            std.debug.print("{s}\ngot: {s}: {s}\n", .{ c.body, m.title, m.body });
            return error.TestUnexpectedResult;
        }
        try std.testing.expectEqual(std.mem.lastIndexOf(u8, src, c.at).?, m.pos);
    }
    // Bound by a field, a `<script>` name, an item, a `{@const}`, a snippet parameter, a
    // lambda, a `match` arm, a `for` pattern, a block local, a handler parameter or a
    // multi-line string the lexer does not read: no boink error.
    const good = [_][2][]const u8{
        .{ "<script lang=\"roc\">\nModel : { d : I64 }\n</script>\n", "<p>{d}</p>" },
        .{ "<script lang=\"roc\">\nModel : { n : I64 }\n\nenv : Str\nenv = \"e\"\n</script>\n", "<p>{env}</p>" },
        .{ head, "<ul>{#each rows as m (m)}<li>{m}</li>{/each}</ul>" },
        .{ head, "<div>{#if True}{@const ev = s}<p>{ev}</p>{/if}</div>" },
        .{ head, "{#snippet sn(env)}<i>{env}</i>{/snippet}<p>{@render sn(s)}</p>" },
        .{ head, "<p>{rows.map(|m| m + 1).len()}</p>" },
        .{ head, "<p>{match rows.first() { Ok(d) => d.to_str() Err(_) => \"\" }}</p>" },
        .{ head, "<p>{{\n\tvar $n = 0\n\tfor d in rows {\n\t\t$n = $n + d\n\t}\n\t$n\n}}</p>" },
        .{ head, "<p>{{\n\tm = count\n\tm\n}}</p>" },
        .{ head, "<b onclick={|ev| s = ev}>x</b>" },
        .{ head, "<b onclick={|_| { d = s\n s = d }}>x</b>" },
        .{ head, "<b onclick={|_| for m in rows { count = count + m }}>x</b>" },
        .{ comp, "<p>{[1].map(|scope| scope + count).len()}</p>" },
    };
    for (good) |c| {
        const src = try std.mem.concat(a, u8, &.{ c[0], c[1] });
        var db: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        _ = compile(a, src, .{ .file = "M.boink", .module = "M" }, &db) catch {
            const m = db.items.items[0];
            std.debug.print("{s}\ngot: {s}: {s}\n", .{ c[1], m.title, m.body });
            return error.TestUnexpectedResult;
        };
    }
}

test "subscriptions (A9): the schema's `value` gives the handler's parameter; another schema, another value" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nimport core.Motion\nModel : { bar : Motion, s : Str }\n</script>\n<main>{#if bar.moving()}<boink:frame on={|e| bar = bar.step(e)} />{/if}<boink:port name=\"p\" on={|e| s = e} /><p>{bar.value()}</p></main>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M" }, &d);
    for ([_][]const u8{ "Sub(\"frame\", \"\", boink_on(\"frame\", ", "e = F64.from_str(boink_ev) ?? 0\n", "e = boink_ev\n", "Sub(\"port\", \"p\", boink_on(\"p\", " }) |n|
        if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, out.roc, "F64.from_str"));
    // Nothing is fixed in gen: another schema's kind with its own value.
    const other: Schema = comptime schemam.resolve(.{
        .name = "test",
        .subs = &.{.{ .kind = "tick", .order = 1, .value = "Num.parse({ev}, 7)", .value_type = "U8" }},
    });
    const s2 = "<script lang=\"roc\">\nModel : { n : U8 }\n</script>\n<main><boink:tick on={|e| n = e} /></main>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = s2 };
    const out2 = try compile(a, s2, .{ .file = "M.boink", .module = "M", .schema = &other }, &d2);
    try std.testing.expect(std.mem.indexOf(u8, out2.roc, "e = Num.parse(boink_ev, 7)\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out2.roc, "Sub(\"tick\", \"\", ") != null);
    // The html schema has no `tick`.
    var d3: Diag = .{ .gpa = a, .file = "M.boink", .src = s2 };
    try std.testing.expectError(error.Reported, compile(a, s2, .{ .file = "M.boink", .module = "M" }, &d3));
    try std.testing.expectEqualStrings("SUBSCRIPTION", d3.items.items[0].title);
}

test "targets (T6): the dvui schema gives View.node, kind 12 live values and its binds; html keeps View.el and tbody" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { n : Str, p : Str, f : F64, on : Bool }\n</script>\n";
    const src = head ++ "<window><column><text_input value={n} oninput={|e| n = e} /><select selected={p} onchange={|e| p = e}><option key=\"a\">A</option></select><label>{p}</label><slider bind:value={f} /><checkbox bind:checked={on} disabled={on}>x</checkbox><table><tr><th>h</th></tr></table></column></window>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d);
    for ([_][]const u8{
        // The view lowering (DL): a scope of the element's holes, the handler's labels.
        "boink_scope(\"/n\", View.node(\"text_input\", [Hole(12, \"value\", boink_t(0)), boink_on(\"input /n\", 0, 0)], []))",
        // `selected` is a live value: `boink_str`, so `{p}` is the same hole (T2: 2 holes, not 3).
        "Hole(12, \"selected\", boink_t(1))",
        "TextOf(boink_t(1))",
        "Hole(12, \"value\", boink_t(2)), boink_on(\"change /f\"",
        "{ ..$boink_m, f: F64.from_str(boink_bound) ?? 0 }",
        "Hole(13, \"checked\"",
        "Hole(13, \"disabled\"",
        "{ ..$boink_m, on: boink_bound == \"true\" }",
        // No `tbody`: `View.node` has no HTML rule, and the op spec agrees.
        "View.node(\"table\", [], [View.node(\"tr\", [], [View.node(\"th\", [], [View.text(\"h\")])])])",
    }) |n|
        if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
    for ([_][]const u8{ "View.el", "tbody", "boink_flag(p)" }) |n| try std.testing.expect(std.mem.indexOf(u8, out.roc, n) == null);
    // HTML: `View.el`, and the op spec puts the rows in a `tbody` as `View.el` does.
    const hs = head ++ "<main><table><tr><td>h</td></tr></table><select value={p}></select></main>";
    var dh: Diag = .{ .gpa = a, .file = "M.boink", .src = hs };
    const oh = try compile(a, hs, .{ .file = "M.boink", .module = "M" }, &dh);
    for ([_][]const u8{ "View.el(\"table\"", "\"tbody\"", "Hole(12, \"value\"" }) |n|
        if (std.mem.indexOf(u8, oh.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, oh.roc });
            return error.TestUnexpectedResult;
        };
    try std.testing.expect(std.mem.indexOf(u8, oh.roc, "View.node") == null);
}

test "XS1: a name that is `on` and a letter, in any case, is a handler; its event is known on every target" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { n : I64, s : Str }\n</script>\n";
    const Case = struct { sc: *const Schema, body: []const u8, title: []const u8, text: []const u8, at: []const u8 };
    const cases = [_]Case{
        .{ .sc = &schemam.html, .body = "<main><b onClick={|_| n = 1}>x</b></main>", .title = "EVENT CASE", .text = "`onClick`: an event handler is written in lower case: `onclick={|_| ...}`. HTML reads attribute names in any case, so `onClick` would be the `onclick` attribute", .at = "onClick" },
        .{ .sc = &schemam.html, .body = "<main><b ONCLICK=\"go()\">x</b></main>", .title = "EVENT CASE", .text = "`ONCLICK`: an event handler is written in lower case: `onclick={|_| ...}`.", .at = "ONCLICK" },
        .{ .sc = &schemam.html, .body = "<main><img oNerror={s} /></main>", .title = "EVENT CASE", .text = "`oNerror`: an event handler is written in lower case: `onerror={|_| ...}`.", .at = "oNerror" },
        .{ .sc = &schemam.html, .body = "<main><b ONCLICK|shape={|_| n = 1}>x</b></main>", .title = "EVENT CASE", .text = "`ONCLICK`: an event handler", .at = "ONCLICK" },
        .{ .sc = &schemam.html, .body = "<main><svg><g onClick=\"go()\"></g></svg></main>", .title = "EVENT CASE", .text = "`onClick`: an event handler", .at = "onClick" },
        .{ .sc = &schemam.html, .body = "<main><b onclck={|_| n = 1}>x</b></main>", .title = "UNKNOWN EVENT", .text = "`onclck`: the html target sends no event `clck`. Did you mean `onclick`? The events are the `events` list of the html schema. A custom element event goes on an element whose tag has a hyphen (`<sl-input>`), or has a hyphen in its name (`onsl-change`); its name is lower-case letters, digits and `-`. A name that starts with `on` and a letter, in any case, is an event handler, never a plain attribute.", .at = "onclck" },
        .{ .sc = &schemam.html, .body = "<main><b onFoo={|_| n = 1}>x</b></main>", .title = "UNKNOWN EVENT", .text = "`onFoo`: the html target sends no event `foo`.", .at = "onFoo" },
        .{ .sc = &schemam.dvui, .body = "<window><button onClick={|_| n = 1}>x</button></window>", .title = "EVENT CASE", .text = "`onClick`: an event handler is written in lower case: `onclick={|_| ...}`.", .at = "onClick" },
        .{ .sc = &schemam.dvui, .body = "<window><button onKeyup={|_| n = 1}>x</button></window>", .title = "UNKNOWN EVENT", .text = "`onKeyup`: the dvui target sends no event `keyup`. The events are the `events` list of the dvui schema.", .at = "onKeyup" },
        .{ .sc = &schemam.macos, .body = "<vstack><button onClick={|_| n = 1}>x</button></vstack>", .title = "EVENT CASE", .text = "`onClick`: an event handler is written in lower case: `onclick={|_| ...}`.", .at = "onClick" },
        .{ .sc = &schemam.macos, .body = "<vstack><button onkeydown={|_| n = 1}>x</button></vstack>", .title = "UNKNOWN EVENT", .text = "`onkeydown`: the macos target sends no event `keydown`. The events are the `events` list of the macos schema.", .at = "onkeydown" },
    };
    for (cases) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, c.body });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M", .schema = c.sc }, &d));
        const m = d.items.items[0];
        if (!std.mem.eql(u8, c.title, m.title) or !std.mem.startsWith(u8, m.body, c.text)) {
            std.debug.print("got: {s}: {s}\n", .{ m.title, m.body });
            return error.TestUnexpectedResult;
        }
        try std.testing.expectEqual(std.mem.indexOf(u8, src, c.at).?, m.pos);
    }
    // The valid neighbours: a known event in lower case, and names that are not `on` and a
    // letter (`on-x`, `data-on`).
    const ok = "<main><b onclick={|_| n = 1} onpointerdown={|_| n = 2} on-x=\"1\" data-on=\"1\">x</b></main>";
    const src = try std.mem.concat(a, u8, &.{ head, ok });
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M" }, &d);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "\"pointerdown\"") != null);
}

test "CE1: custom element events on html; the case of the whole name; ON ATTRIBUTE" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { n : I64, s : Str }\n</script>\n";
    const Case = struct { sc: *const Schema = &schemam.html, body: []const u8, title: []const u8, text: []const u8, at: []const u8 };
    const cases = [_]Case{
        // No hyphen in the tag or the name: the typo check stays.
        .{ .body = "<main><div onmychange={|_| n = 1}></div></main>", .title = "UNKNOWN EVENT", .text = "`onmychange`: the html target sends no event `mychange`. Did you mean `onchange`? The events are the `events` list of the html schema. A custom element event goes on an element whose tag has a hyphen (`<sl-input>`), or has a hyphen in its name (`onsl-change`); its name is lower-case letters, digits and `-`.", .at = "onmychange" },
        .{ .body = "<main><div onclck={|_| n = 1}></div></main>", .title = "UNKNOWN EVENT", .text = "`onclck`: the html target sends no event `clck`. Did you mean `onclick`?", .at = "onclck" },
        // The name's characters: lower-case letters, digits and `-` only.
        .{ .body = "<main><x-ce onmy_change={|_| n = 1}></x-ce></main>", .title = "UNKNOWN EVENT", .text = "`onmy_change`: the html target sends no event `my_change`.", .at = "onmy_change" },
        .{ .body = "<main><x-ce onx$y={|_| n = 1}></x-ce></main>", .title = "UNKNOWN EVENT", .text = "`onx$y`: the html target sends no event `x$y`.", .at = "onx$y" },
        .{ .body = "<main><div onsl-change.x={|_| n = 1}></div></main>", .title = "UNKNOWN EVENT", .text = "`onsl-change.x`: the html target sends no event", .at = "onsl-change.x" },
        // The case of the whole name (F1): `onkeyDown` would listen to `keyDown`.
        .{ .body = "<main><b onkeyDown={|_| n = 1}>x</b></main>", .title = "EVENT CASE", .text = "`onkeyDown`: an event handler is written in lower case: `onkeydown={|_| ...}`. HTML reads attribute names in any case, so `onkeyDown` would be the `onkeydown` attribute, and its text would run as script.", .at = "onkeyDown" },
        .{ .body = "<main><x-ce onmyChange={|_| n = 1}></x-ce></main>", .title = "EVENT CASE", .text = "`onmyChange`: an event handler is written in lower case: `onmychange={|_| ...}`. HTML reads attribute names in any case, so `onmyChange` would be the `onmychange` attribute, and its text would run as script. A custom event name with upper-case letters cannot be written in a template: listen to it with `Html.on` in a plain view.", .at = "onmyChange" },
        .{ .body = "<main><x-ce onSl-change={|_| n = 1}></x-ce></main>", .title = "EVENT CASE", .text = "`onSl-change`: an event handler is written in lower case: `onsl-change={|_| ...}`.", .at = "onSl-change" },
        // A text value or no value on a name that is not a known event, in any case.
        .{ .body = "<main><x-ce onsl-change=\"go()\"></x-ce></main>", .title = "ON ATTRIBUTE", .text = "`onsl-change` starts with `on` and a letter: a template reads such a name as an event handler, never as a plain attribute. Browsers run the text of handler attributes that are not in the `events` list (Chromium: `onwebkitanimationend`, `onsearch`), and they add new ones. Use another name (`data-onsl-change`). For a custom element event, write a handler: `onsl-change={|e| ...}`.", .at = "onsl-change" },
        .{ .body = "<main><x-ce ONSL-CHANGE=\"go()\"></x-ce></main>", .title = "ON ATTRIBUTE", .text = "`ONSL-CHANGE` starts with `on` and a letter", .at = "ONSL-CHANGE" },
        .{ .body = "<main><p one=\"x\">x</p></main>", .title = "ON ATTRIBUTE", .text = "`one` starts with `on` and a letter", .at = "one" },
        .{ .body = "<main><p onboarding>x</p></main>", .title = "ON ATTRIBUTE", .text = "`onboarding` starts with `on` and a letter", .at = "onboarding" },
        .{ .body = "<main><p onwebkitanimationend=\"go()\">x</p></main>", .title = "ON ATTRIBUTE", .text = "`onwebkitanimationend` starts with `on` and a letter", .at = "onwebkitanimationend" },
        .{ .body = "<main><p one=\"a{s}\">x</p></main>", .title = "ON ATTRIBUTE", .text = "`one` starts with `on` and a letter", .at = "one" },
        // A custom handler is a handler: its value needs a parameter.
        .{ .body = "<main><x-ce onsl-change={s}></x-ce></main>", .title = "HANDLER PARAMETER", .text = "`onsl-change` needs a parameter before its statements", .at = "onsl-change" },
        // A known event keeps today's titles for a text value.
        .{ .body = "<main><b onclick=\"go()\">x</b></main>", .title = "HANDLER", .text = "`onclick` needs statements in braces", .at = "onclick" },
        // Closed schemas have no custom events: a hyphen does not help.
        .{ .sc = &schemam.dvui, .body = "<window><button onmy-x={|_| n = 1}>x</button></window>", .title = "UNKNOWN EVENT", .text = "`onmy-x`: the dvui target sends no event `my-x`. The events are the `events` list of the dvui schema.", .at = "onmy-x" },
        .{ .sc = &schemam.dvui, .body = "<window><button one=\"x\">x</button></window>", .title = "ON ATTRIBUTE", .text = "`one` starts with `on` and a letter: a template reads such a name as an event handler, never as a plain attribute. Use another name (`data-one`).", .at = "one" },
        .{ .sc = &schemam.macos, .body = "<vstack><button onmy-x={|_| n = 1}>x</button></vstack>", .title = "UNKNOWN EVENT", .text = "`onmy-x`: the macos target sends no event `my-x`.", .at = "onmy-x" },
    };
    for (cases) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, c.body });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M", .schema = c.sc }, &d));
        const m = d.items.items[0];
        if (!std.mem.eql(u8, c.title, m.title) or !std.mem.startsWith(u8, m.body, c.text)) {
            std.debug.print("{s}\ngot: {s}: {s}\n", .{ c.body, m.title, m.body });
            return error.TestUnexpectedResult;
        }
        try std.testing.expectEqual(std.mem.indexOf(u8, src, c.at).?, m.pos);
    }
    // Accepted: a hyphen in the tag (any name), a hyphen in the name (any tag, the wrapper),
    // digits, modifiers. The name goes to the handler as written.
    const ok = "<main><div onsl-change={|e| s = e}><sl-input onsl-input|stop={|e| s = e} onpicked={|_| n = 1} onx2={|_| n = 2}></sl-input></div></main>";
    const src = try std.mem.concat(a, u8, &.{ head, ok });
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M" }, &d);
    for ([_][]const u8{ "\"sl-change\"", "\"sl-input", "\"picked\"", "\"x2\"" }) |n|
        if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
}

test "XS1: an attribute name in the HTML grammar; a `style:` name is one CSS property" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { n : Str, v : Str }\n</script>\n";
    const Case = struct { body: []const u8, title: []const u8, text: []const u8, at: []const u8 };
    const cases = [_]Case{
        .{ .body = "<main><p {v}>x</p></main>", .title = "ATTRIBUTE NAME", .text = "`{v}`: an attribute name is text, not an expression in braces.", .at = "{v}>" },
        .{ .body = "<main><p {...v}>x</p></main>", .title = "ATTRIBUTE NAME", .text = "`{...v}`: an attribute name is text", .at = "{...v}" },
        .{ .body = "<main><p {n}={v}>x</p></main>", .title = "ATTRIBUTE NAME", .text = "`{n}`: an attribute name is text", .at = "{n}=" },
        .{ .body = "<main><p {@attach v}>x</p></main>", .title = "ATTRIBUTE NAME", .text = "`{@attach`: an attribute name is text", .at = "{@attach" },
        .{ .body = "<main><p a\"b={v}>x</p></main>", .title = "ATTRIBUTE NAME", .text = "`a\"b`: an attribute name has no `\"`.", .at = "\"b=" },
        .{ .body = "<main><p a'b={v}>x</p></main>", .title = "ATTRIBUTE NAME", .text = "`a'b`: an attribute name has no `'`.", .at = "'b=" },
        .{ .body = "<main><p a<b={v}>x</p></main>", .title = "ATTRIBUTE NAME", .text = "`a<b`: an attribute name has no `<`.", .at = "<b=" },
        .{ .body = "<main><p a/onclick={v}>x</p></main>", .title = "ATTRIBUTE NAME", .text = "`a/onclick`: an attribute name has no `/`.", .at = "/onclick" },
        .{ .body = "<main><img/src={v} /></main>", .title = "ATTRIBUTE NAME", .text = "`/src`: an attribute name has no `/`.", .at = "/src" },
        .{ .body = "<main><p a\x01b={v}>x</p></main>", .title = "ATTRIBUTE NAME", .text = "`a\x01b`: an attribute name has no U+0001.", .at = "\x01" },
        .{ .body = "<main><p class:a{n}={v == \"\"}>x</p></main>", .title = "ATTRIBUTE NAME", .text = "`class:a{n}`: an attribute name has no `{`.", .at = "{n}" },
        .{ .body = "<main><p style:={v}>x</p></main>", .title = "STYLE", .text = "`style:` names no CSS property: write the property after `style:`, `style:color={v}`.", .at = "style:" },
        .{ .body = "<main><p style:color;background={v}>x</p></main>", .title = "STYLE", .text = "`style:color;background`: `color;background` is not a CSS property name. A `style:` name is one property, in letters, digits and `-` (`style:background-color={v}`), or a custom property (`style:--gap={v}`).", .at = "color;" },
        .{ .body = "<main><p style:color:red={v}>x</p></main>", .title = "STYLE", .text = "`style:color:red`: `color:red` is not a CSS property name.", .at = "color:red" },
        .{ .body = "<main><p style:-={v}>x</p></main>", .title = "STYLE", .text = "`style:-`: `-` is not a CSS property name.", .at = "-=" },
        .{ .body = "<main><p style:--={v}>x</p></main>", .title = "STYLE", .text = "`style:--`: `--` is not a CSS property name.", .at = "--=" },
        .{ .body = "<main><p style:1x={v}>x</p></main>", .title = "STYLE", .text = "`style:1x`: `1x` is not a CSS property name.", .at = "1x=" },
        .{ .body = "<main><p style:café={v}>x</p></main>", .title = "STYLE", .text = "`style:café`: `café` is not a CSS property name.", .at = "café=" },
    };
    for (cases) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, c.body });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M" }, &d));
        const m = d.items.items[0];
        if (!std.mem.eql(u8, c.title, m.title) or !std.mem.startsWith(u8, m.body, c.text)) {
            std.debug.print("got: {s}: {s}\n", .{ m.title, m.body });
            return error.TestUnexpectedResult;
        }
        try std.testing.expectEqual(std.mem.indexOf(u8, src, c.at).?, m.pos);
    }
    // The valid neighbours: a property, a vendor property, custom properties (one with non-ASCII
    // characters, as CSS allows), names with `-`, `_`, `:` and `.`.
    const ok = "<main><p style:color={v} style:-webkit-mask={v} style:--gap_1={v} style:--café={v} data-x_y.z=\"1\" xlink:href=\"#a\">x</p></main>";
    const src = try std.mem.concat(a, u8, &.{ head, ok });
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    _ = try compile(a, src, .{ .file = "M.boink", .module = "M" }, &d);
    try std.testing.expect(schemam.isCssProperty("background-color") and schemam.isCssProperty("--x") and schemam.isCssProperty("--café") and !schemam.isCssProperty("café") and !schemam.isCssProperty("-1") and !schemam.isCssProperty("a b"));
}

test "targets (T6): a closed vocabulary; an unknown element, attribute or event is an error at its place" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { n : I64, s : Str }\n</script>\n";
    const cases = [_]struct { body: []const u8, title: []const u8, text: []const u8, at: []const u8, html: bool = true }{
        .{ .body = "<window><colum pad=\"1\"></colum></window>", .title = "UNKNOWN ELEMENT", .text = "`<colum>`: the dvui target has no element `colum`. Did you mean `<column>`?", .at = "colum pad" },
        .{ .body = "<window><div></div></window>", .title = "UNKNOWN ELEMENT", .text = "`<div>`: the dvui target has no element `div`.", .at = "div>" },
        .{ .body = "<window><label font_siz=\"24\">{n}</label></window>", .title = "UNKNOWN ATTRIBUTE", .text = "`font_siz` is not an attribute of `<label>` in the dvui target. Did you mean `font_size`?", .at = "font_siz" },
        .{ .body = "<window><label value={s}>x</label></window>", .title = "UNKNOWN ATTRIBUTE", .text = "`value` is not an attribute of `<label>` in the dvui target.", .at = "value" },
        .{ .body = "<window><button hover:bgg=\"#fff\">x</button></window>", .title = "UNKNOWN ATTRIBUTE", .text = "`hover:bgg` is not an attribute of `<button>` in the dvui target. Did you mean `bg`?", .at = "hover:", .html = false },
        .{ .body = "<window><button onkeyup={|_| n = 1}>x</button></window>", .title = "UNKNOWN EVENT", .text = "`onkeyup`: the dvui target sends no event `keyup`. The events are the `events` list of the dvui schema.", .at = "onkeyup" },
        .{ .body = "<window><label style:color={s}>x</label></window>", .title = "UNKNOWN DIRECTIVE", .text = "`style:color`: there is no directive `style:`.", .at = "style:", .html = false },
        // T8: a `bind:` on an element with no entry names the elements that have it.
        .{ .body = "<window><label bind:value={s}>x</label></window>", .title = "BIND", .text = "`bind:value`: `<label>` has no `bind:` entry in the dvui target. `bind:value` is on `<text_input>`, `<text_area>` and `<slider>`.", .at = "bind:", .html = false },
        .{ .body = "<window><label bind:open={s}>x</label></window>", .title = "BIND", .text = "`bind:open`: `<label>` has no `bind:` entry in the dvui target. The dvui target has no `bind:open`.", .at = "bind:", .html = false },
    };
    for (cases) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, c.body });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d));
        const m = d.items.items[0];
        try std.testing.expectEqualStrings(c.title, m.title);
        if (!std.mem.startsWith(u8, m.body, c.text)) {
            std.debug.print("got: {s}\n", .{m.body});
            return error.TestUnexpectedResult;
        }
        try std.testing.expectEqual(std.mem.indexOf(u8, src, c.at).?, m.pos);
        // HTML is open: the same names pass (no `<window>` rule in HTML). `hover:` and
        // `style:` are a DVUI pass prefix and an HTML directive.
        if (c.html) {
            var dh: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
            _ = try compile(a, src, .{ .file = "M.boink", .module = "M" }, &dh);
        }
    }
    // AX4: `label` on an element that takes `aria-label` suggests it (macos).
    for ([_][2][]const u8{ .{ "asset-image", "<vstack><asset-image asset=\"a.png\" label=\"A\" /></vstack>" }, .{ "surface", "<vstack><surface label=\"Plot\" scene={[]} /></vstack>" } }) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, c[1] });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &schemam.macos }, &d));
        const m = d.items.items[0];
        try std.testing.expectEqualStrings("UNKNOWN ATTRIBUTE", m.title);
        try std.testing.expectEqualStrings(try std.fmt.allocPrint(a, "`label` is not an attribute of `<{s}>` in the macos target. Did you mean `aria-label`?", .{c[0]}), m.body);
        try std.testing.expectEqual(std.mem.indexOf(u8, src, "label=").?, m.pos);
    }
    // Known names pass: state props, a component, a subscription, `class:` (`in:` since E8:
    // test "the dvui target lowers `in:`").
    const ok = head ++ "<window><button hover:bg=\"#fff\" class:on={n > 0}>x</button><boink:window event=\"files\" on={|e| s = e} /><boink:every ms=\"10\" on={|_| n = n + 1} /></window>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = ok };
    _ = try compile(a, ok, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d);
    // A window event that the host does not send.
    const bad = head ++ "<window><boink:window event=\"resize\" on={|e| s = e} /></window>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = bad };
    try std.testing.expectError(error.Reported, compile(a, bad, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d2));
    try std.testing.expectEqualStrings("SUBSCRIPTION", d2.items.items[0].title);
}

test "typed attributes (T7): an encoder hole with its import and map entry; the words of a static value" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { n : I64, s : Str }\n</script>\n";
    const src = head ++ "<window><column width={Fill} gap={8} align=\"center\"><button hover:bg={Token(Primary)} weight=\"700\" open={n > 0}>x</button></column></window>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d);
    for ([_][]const u8{ "\nimport dvui.Style\n", "\nimport dvui.Color\n", "Style.size_wire(Fill)", "U32.to_str(8)", "Color.to_wire(Token(Primary))", "if (n > 0) \"true\" else \"false\"", "Hole(11, \"width\", boink_t(", "Hole(11, \"hover:bg\", boink_t(", "Static(\"align\", \"center\")" }) |w| {
        if (std.mem.indexOf(u8, out.roc, w) == null) {
            std.debug.print("missing: {s}\n", .{w});
            return error.TestUnexpectedResult;
        }
    }
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "boink_str") == null);
    // The value is mapped: the map has an entry from `Fill` in the call to `Fill` in the source.
    const gl = std.mem.count(u8, out.roc[0..std.mem.indexOf(u8, out.roc, "Style.size_wire(Fill)").?], "\n") + 1;
    const line = out.roc[std.mem.lastIndexOfScalar(u8, out.roc[0..std.mem.indexOf(u8, out.roc, "Style.size_wire(Fill)").?], '\n').? + 1 ..];
    const gc = std.mem.indexOf(u8, line, "Fill)").? + 1;
    const sp = diagm.lineCol(src, @intCast(std.mem.indexOf(u8, src, "Fill}").?));
    const entry = try std.fmt.allocPrint(a, "\n{d} {d} {d} {d} 4\n", .{ gl, gc, sp.line, sp.col });
    if (std.mem.indexOf(u8, out.map, entry) == null) {
        std.debug.print("no map entry {s} in:\n{s}\n", .{ entry, out.map });
        return error.TestUnexpectedResult;
    }
    // HTML has no typed attributes: the same names are plain `boink_str` holes.
    // (`hover:` is a DVUI pass prefix, not an HTML one.)
    const hsrc = head ++ "<window><column width={Fill} gap={8} align=\"center\"><button weight=\"700\" open={n > 0}>x</button></column></window>";
    var dh: Diag = .{ .gpa = a, .file = "M.boink", .src = hsrc };
    const oh = try compile(a, hsrc, .{ .file = "M.boink", .module = "M" }, &dh);
    try std.testing.expect(std.mem.indexOf(u8, oh.roc, "boink_str(Fill)") != null and std.mem.indexOf(u8, oh.roc, "import dvui") == null);
    // A static value not in the words: an error at the value, with a hint or the list.
    const cases = [_]struct { body: []const u8, text: []const u8, at: []const u8, html: bool = true }{
        .{ .body = "<window><label weight=\"bold\">x</label></window>", .text = "`weight=\"bold\"`: the dvui target has no `weight` value `bold`. The values are `400` and `700`. Or a typed value in braces", .at = "bold" },
        .{ .body = "<window><column align=\"centre\"></column></window>", .text = "`align=\"centre\"`: the dvui target has no `align` value `centre`. Did you mean `center`?", .at = "centre" },
        .{ .body = "<window><label wrap>x</label></window>", .text = "`wrap=\"\"`: the dvui target has no `wrap` value ``. The values are `clip`, `ellipsis` and `words`.", .at = "wrap" },
        .{ .body = "<window><button hover:cursor=\"hand\">x</button></window>", .text = "`hover:cursor=\"hand\"`: the dvui target has no `cursor` value `hand`.", .at = "hand", .html = false },
    };
    for (cases) |c| {
        const s2 = try std.mem.concat(a, u8, &.{ head, c.body });
        var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = s2 };
        try std.testing.expectError(error.Reported, compile(a, s2, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d2));
        const m = d2.items.items[0];
        try std.testing.expectEqualStrings("UNKNOWN VALUE", m.title);
        if (!std.mem.startsWith(u8, m.body, c.text)) {
            std.debug.print("got: {s}\n", .{m.body});
            return error.TestUnexpectedResult;
        }
        try std.testing.expectEqual(std.mem.indexOf(u8, s2, c.at).?, m.pos);
        // HTML: the same text passes.
        if (c.html) {
            var dh2: Diag = .{ .gpa = a, .file = "M.boink", .src = s2 };
            _ = try compile(a, s2, .{ .file = "M.boink", .module = "M" }, &dh2);
        }
    }
}

test "view lowering (DL): label scopes and handler labels in the DVUI view; no op list; html unchanged" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nTodo : { id : Str, done : Bool }\nModel : { todos : List(Todo), draft : Str, dark : Bool }\n</script>\n";
    const body = "<window title={draft} theme={if dark \"d\" else \"l\"}><column><button onclick={|_| dark = !dark}>t</button><button onclick={|_| model = model}>all</button>{#each todos as t (t.id)}<checkbox bind:checked={t.done} />{/each}</column><label>{draft}</label></window>";
    const src = head ++ body;
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui, .explain = .text }, &d);
    for ([_][]const u8{
        // A window with 2 holes: one scope, the union of their sets.
        "boink_view =\n\tboink_scope(\n\t\t\"/draft /dark\",\n\t\tView.node(\n\t\t\t\"window\"",
        // A handler states its labels; a handler that writes all states `/` in a scope.
        "boink_on(\"click /dark\", 0, 0)",
        "boink_on(\"click /\", 0, 1)",
        // The each: a scope of its keys, then the stored mark (W5) right before it.
        "boink_scope(\"/todos\", boink_scope(\"=\", Each(boink_k(0), ",
        // An item: its hole's set, its bound path alone (AW13); an item write (W6).
        "boink_scope(\"/todos.done\", View.node(\"checkbox\", [Hole(13, \"checked\", boink_t(2)), boink_on(\"change /todos[].done\", 0, 2)], []))",
        // A text hole has its element's scope (`/draft`, narrower than the window's).
        "boink_scope(\"/draft\", View.node(\"label\", [], [TextOf(boink_t(0))]))",
        "boink_scope = |boink_l, boink_v| Keyed(\"\\u(1)${boink_l}\", boink_v)",
    }) |n|
        if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
    // No op list, no `ops`, no `Template` import.
    for ([_][]const u8{ "boink_spec_", "boink_template", "ops = ", "import core.Template" }) |n| try std.testing.expect(std.mem.indexOf(u8, out.roc, n) == null);
    // `boink explain`: the holes of the window share one set.
    try std.testing.expect(std.mem.indexOf(u8, out.explain, "scope  <window>  reads draft dark (title and theme share it)") != null);
    // A component: relative scopes (AW14b) and relative write labels (AW14 D2): the use's
    // write base joins them.
    const comp = "<script lang=\"roc\" component>\nBinds : { n : I64 }\n</script>\n<row><label>{n}</label><button onclick={|_| n = n + 1}>+</button></row>";
    var dc: Diag = .{ .gpa = a, .file = "C.boink", .src = comp };
    const oc = try compile(a, comp, .{ .file = "C.boink", .module = "C", .schema = &schemam.dvui }, &dc);
    for ([_][]const u8{ "boink_scope(\"/", "boink_template", "click /" }) |n| try std.testing.expect(std.mem.indexOf(u8, oc.roc, n) == null);
    try std.testing.expect(std.mem.indexOf(u8, oc.roc, "boink_scope(\"n\", View.node(\"label\", [], [TextOf(boink_t(boink_step, boink_props, 0))]))") != null);
    try std.testing.expect(std.mem.indexOf(u8, oc.roc, "boink_on(boink_step, boink_props, \"click n\", 0, 0)") != null);
    // HTML (`ops`): no scope in the view, no labels on its events, the op list.
    const hs = head ++ "<main title={draft}><button onclick={|_| dark = !dark}>t</button></main>";
    var dh: Diag = .{ .gpa = a, .file = "M.boink", .src = hs };
    const oh = try compile(a, hs, .{ .file = "M.boink", .module = "M" }, &dh);
    try std.testing.expect(std.mem.indexOf(u8, oh.roc, "boink_scope") == null and std.mem.indexOf(u8, oh.roc, "boink_on(\"click\", 0, 0)") != null);
    try std.testing.expect(std.mem.indexOf(u8, oh.roc, "boink_template") != null and std.mem.indexOf(u8, oh.roc, "import core.Template") != null);
}

test "view lowering (DL): show, switch and key restart at the root; a pair scope; a keyed task" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nRow : { id : Str, n : I64 }\nModel : { rows : List(Row), sel : Str, open : Bool, tab : I64, k : Str }\n</script>\n";
    const body = "<window>{#if open}<label>{tab}</label>{/if}{#key k}<label>{k}</label>{/key}<column>{#each rows as r (r.id) select={sel}}<label>{r.n}</label>{/each}</column></window>";
    const src = head ++ body;
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d);
    for ([_][]const u8{
        // A show: its hole's set; its child is in the same template.
        "boink_scope(\"/open\", Show(",
        "boink_scope(\"/tab\", View.node(\"label\"",
        // `{#key}`: its hole's set; the branch is a root (all): the label scope is `/k` again.
        "boink_scope(\"/k\", Switch(1, ",
        "|_| boink_scope(\"/k\", View.node(\"label\"",
        // A select each: a pair of its keys and its selected-key hole.
        "boink_scope(\"/rows|/sel\", ",
    }) |n|
        if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
}

test "targets (T11): macos; an item of an each in a list is one element; typed entries by tag" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { xs : List({ id : U64, t : Str, on : Bool }), s : Str }\n</script>\n";
    const cases = [_]struct { body: []const u8, text: []const u8, at: []const u8 }{
        .{ .body = "<list>{#each xs as x (x.id)}<row></row><row></row>{/each}</list>", .text = "`<row>`: a second top-level element in an item of an `{#each}` in `<list>`.", .at = "<row></row>{/each}" },
        .{ .body = "<list>{#each xs as x (x.id)}{#if x.on}<row></row>{/if}{/each}</list>", .text = "An item of an `{#each}` in `<list>` is one table row", .at = "{#if" },
        .{ .body = "<list>{#each xs as x (x.id)}<row></row> {x.t}{/each}</list>", .text = "An item of an `{#each}` in `<list>` is one table row", .at = "{x.t}" },
        .{ .body = "<list>{#each xs as x (x.id)}<row></row>{:else}<row></row><row></row>{/each}</list>", .text = "`<row>`: a second top-level element", .at = "<row></row>{/each}" },
        .{ .body = "<list>{#each xs as x (x.id)}{@const u = x.t}{/each}</list>", .text = "An item of this `{#each}` in `<list>` is one table row, so its body is one element; it has none.", .at = "{#each" },
    };
    for (cases) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, c.body });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &schemam.macos }, &d));
        const m = d.items.items[0];
        try std.testing.expectEqualStrings("TABLE ROW", m.title);
        if (!std.mem.startsWith(u8, m.body, c.text)) {
            std.debug.print("got: {s}\n", .{m.body});
            return error.TestUnexpectedResult;
        }
        try std.testing.expectEqual(std.mem.indexOf(u8, src, c.at).?, m.pos);
    }
    // One element per item passes, with white space and `{@const}` beside it; an each that is
    // not a child of the list is not a table's.
    const ok = head ++ "<vstack><list>\n{#each xs as x (x.id)}\n{@const u = x.t}\n<row><text>{u}</text></row>\n{/each}</list>{#each xs as x (x.id)}<row></row>{/each}</vstack>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = ok };
    _ = try compile(a, ok, .{ .file = "M.boink", .module = "M", .schema = &schemam.macos }, &d);
    // Typed by tag: `align` of a vertical and a horizontal stack, and the static words of each.
    const typed = head ++ "<vstack align={Fill}><hstack align={FirstBaseline}><text-field bezel={Rounded} /><button bezel={Push}>b</button></hstack></vstack>";
    var dt: Diag = .{ .gpa = a, .file = "M.boink", .src = typed };
    const out = try compile(a, typed, .{ .file = "M.boink", .module = "M", .schema = &schemam.macos }, &dt);
    for ([_][]const u8{ "Mac.horizontal_align_word(Fill)", "Mac.vertical_align_word(FirstBaseline)", "Mac.field_bezel_word(Rounded)", "Mac.bezel_word(Push)", "import macos.Mac" }) |n|
        if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
    const word = head ++ "<hstack align=\"leading\"></hstack>";
    var dw: Diag = .{ .gpa = a, .file = "M.boink", .src = word };
    try std.testing.expectError(error.Reported, compile(a, word, .{ .file = "M.boink", .module = "M", .schema = &schemam.macos }, &dw));
    try std.testing.expectEqualStrings("UNKNOWN VALUE", dw.items.items[0].title);
}

test "IT1: an each over a Dict, a Set, a range or a call makes its list from the source; a List field keeps its accessor; a pattern binds its names" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { users : Dict(U64, { name : Str }), tags : Set(Str), xs : List(Str), rs : List({ id : U64, t : Str }), n : U64, picked : U64 }\n</script>\n";
    const src = head ++ "<ul>{#each users as (id, u), i (id)}<li onclick={|_| picked = id}>{u.name}{i}</li>{:else}<p>none</p>{/each}" ++
        "{#each tags as t (t)}<b>{t}</b>{/each}{#each 0..<n as k (k)}<i>{k}</i>{/each}{#each xs as x (x)}<p>{x}</p>{/each}" ++
        "{#each rs as { id, t }, j (id)}<s>{t}{j}</s>{/each}</ul>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M" }, &d);
    for ([_][]const u8{
        // The accessor and the keys of the Dict each: the names the source reads, then the list.
        "boink_item_0 : Model, List(U64), U64 -> _\nboink_item_0 = |boink_m, boink_env, boink_d| {\n\tusers = boink_m.users\n\tList.from_iter((users).iter()).get(boink_env.get(boink_d) ?? 0) ?? crash",
        "List.from_iter((users).iter()).map(|(id, _)| boink_str(id))",
        "List.from_iter((tags).iter()).map(|t| boink_str(t))",
        "List.from_iter((0..<n).iter()).map(|k| boink_str(k))",
        // `{:else}` tests the made list.
        "boink_flag(List.from_iter((users).iter()).is_empty())",
        // A name of a tuple pattern is read through a pattern of its own: Roc cannot read `.1` of a tuple it does not know.
        "u = (|(_, boink_ep)| boink_ep)(boink_ei0)",
        "(|(boink_ep, _)| boink_ep)(boink_ei0)",
        // A List field keeps the stored accessor, with a pattern too (a record field is read by name).
        "boink_xs.get(",
        "boink_item_4 : Model, List(U64), U64 -> { id : U64, t : Str }",
        "t = boink_ei4.t",
        "boink_range(boink_m.rs, boink_env, boink_d).map(|{ id, t: _ }| boink_str(id))",
    }) |n| {
        const want = if (std.mem.eql(u8, n, "boink_xs.get(")) "boink_m.xs.get(boink_env.get(boink_d) ?? 0)" else n;
        if (std.mem.indexOf(u8, out.roc, want) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ want, out.roc });
            return error.TestUnexpectedResult;
        }
    }
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "List.from_iter((xs)") == null);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "boink_over_") == null);
}

test "IT1: the items of an each that is not a List field with a plain name are read-only, with the fix; a pattern that can fail is an error" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { users : Dict(U64, { name : Str }), tags : Set(Str), crowd : Set({ name : Str }), rs : List({ id : U64, t : Str }), p : U64 }\n</script>\n";
    const cases = [_]struct { body: []const u8, title: []const u8, text: []const u8 }{
        .{ .body = "{#each users as (id, u) (id)}<b onclick={|_| u.name = \"x\"}>b</b>{/each}", .title = "EACH WRITE", .text = "A write to `u`, bound by the pattern of `{#each users}`" },
        .{ .body = "{#each users as e (e.0)}<b onclick={|_| drop(e)}>b</b>{/each}", .title = "EACH WRITE", .text = "Write the container: `users = users.insert(key, value)` or `users = users.remove(key)`." },
        .{ .body = "{#each crowd as e (e.name)}<b onclick={|_| e.name = \"x\"}>b</b>{/each}", .title = "EACH WRITE", .text = "This handler writes `e`, an item of `{#each crowd}`" },
        .{ .body = "{#each tags as t (t)}<input bind:value={t} />{/each}", .title = "EACH WRITE", .text = "`bind:value` writes `t`, an item of `{#each tags}`" },
        .{ .body = "{#each tags as t (t)}<b onclick={|_| drop(t)}>b</b>{/each}", .title = "EACH WRITE", .text = "Write the container: `tags = tags.insert(item)` or `tags = tags.remove(item)`." },
        .{ .body = "{#each tags as t (t) select={p}}<b>{t}</b>{/each}", .title = "EACH WRITE", .text = "Keep the selected key in a field and test it: `onclick={|_| picked = t}` and `class:selected={picked == t}`." },
        .{ .body = "{#each rs as { id, t } (id)}<input bind:value={t} />{/each}", .title = "EACH WRITE", .text = "Name the item to write its fields: `{#each rs as item (id)}`." },
        .{ .body = "{#each tags as t (t) window={p}}<b>{t}</b>{/each}", .title = "WINDOW", .text = "a windowed each is over a root List field of the model, with a plain item name" },
        .{ .body = "{#each rs as Ok(x) (x)}<b>{x}</b>{/each}", .title = "EACH PATTERN", .text = "`Ok` in the pattern of `{#each}`" },
        .{ .body = "{#each rs as (a, [b, ..]) (a)}<b>{a}</b>{/each}", .title = "EACH PATTERN", .text = "`[` in the pattern of `{#each}`" },
        .{ .body = "{#each rs as (a, a) (a)}<b>{a}</b>{/each}", .title = "EACH PATTERN", .text = "`a` is bound twice in the pattern." },
        .{ .body = "{#each rs.keep_if(|r| r.id > 0) as { id, t } (id)}<b>{t}</b>{/each}", .title = "EACH PATTERN", .text = "A pattern with `keep_if`" },
        .{ .body = "{#each rs.keep_if(|r| r.id > 0) as r, i (r.id)}<b>{i}</b>{/each}", .title = "EACH", .text = "number the kept items by iterating them: `{#each rs.keep_if(|r| r.id > 0).iter() as r, i (r.id)}` (read-only)." },
    };
    var bad = false;
    for (cases) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, "<ul>", c.body, "</ul>" });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        if (compile(a, src, .{ .file = "M.boink", .module = "M" }, &d)) |_| {
            std.debug.print("compiled: {s}\n", .{c.body});
            bad = true;
            continue;
        } else |_| {}
        const m = d.items.items[0];
        if (!std.mem.eql(u8, c.title, m.title) or std.mem.indexOf(u8, m.body, c.text) == null) {
            std.debug.print("{s}\nwant: {s}: {s}\ngot: {s}: {s}\n", .{ c.body, c.title, c.text, m.title, m.body });
            bad = true;
        }
    }
    if (bad) return error.TestUnexpectedResult;
    // A List field with a plain name keeps its writable items, and a read-only each may write a model field and use `Ctx`.
    const ok = head ++ "<ul>{#each rs as r (r.id)}<b onclick={|_| r.t = \"x\"}>{r.t}</b>{/each}{#each users as (id, u) (id)}<b onclick={|_| p = id}>{u.name}</b>{/each}</ul>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = ok };
    _ = try compile(a, ok, .{ .file = "M.boink", .module = "M" }, &d);
    // A `Ctx` handler in such an item has the root's `Ctx`: no zoom of the item, which is no place.
    const with_ctx = head ++ "<ul>{#each users as (id, u) (id)}<b onclick={|_, ctx| p = id}>{u.name}</b>{/each}</ul>";
    var dc: Diag = .{ .gpa = a, .file = "M.boink", .src = with_ctx };
    const out = try compile(a, with_ctx, .{ .file = "M.boink", .module = "M" }, &dc);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "boink_zoom_") == null);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "Ctx.zoom") == null);
}

test "each key (4.4): a key that reads the index is an error at the use; a field named like the index is not" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { hs : List({ id : Str, i : U64 }), sel : Str }\n</script>\n";
    const text = "The key reads the index `i`: a key by index follows the place, not the item, and the keys hole does not bind the index. Key by a field of the item (`(h.id)`).";
    // `at`: the text just after the use of the index that the error points to.
    const bad = [_]struct { key: []const u8, at: []const u8, sel: bool = false }{
        .{ .key = "(i)", .at = "i)" },
        .{ .key = "(i.to_str())", .at = "i.to_str" },
        .{ .key = "(h.i + i)", .at = "i)" },
        .{ .key = "(Str.concat(h.id, i.to_str()))", .at = "i.to_str" },
        .{ .key = "(i)", .at = "i)", .sel = true },
    };
    for (bad) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, "<ul>{#each hs as h, i ", c.key, if (c.sel) " select={sel}" else "", "}<li>{h.id}</li>{/each}</ul>" });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M" }, &d));
        const m = d.items.items[0];
        try std.testing.expectEqualStrings("EACH KEY", m.title);
        try std.testing.expectEqualStrings(text, m.body);
        const key_at = std.mem.indexOf(u8, src, c.key).?;
        try std.testing.expectEqual(key_at + std.mem.indexOf(u8, c.key, c.at).?, m.pos);
    }
    // Not the index: a field `h.i`, the item, the key with no index.
    for ([_][]const u8{ "{#each hs as h, i (h.i)}", "{#each hs as h, i (h.id)}", "{#each hs as h (h.i)}" }) |open| {
        const src = try std.mem.concat(a, u8, &.{ head, "<ul>", open, "<li>{h.id}</li>{/each}</ul>" });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        const out = try compile(a, src, .{ .file = "M.boink", .module = "M" }, &d);
        try std.testing.expect(std.mem.indexOf(u8, out.roc, "boink_str(i)") == null);
    }
}

test "handler bodies (R1): leaves, runs and V's arm reports, from the tokens" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nModel : { n : I64, s : Str, t : Str }\n</script>\n" ++
        "<main onkeydown={|e|\n\tmatch e.key {\n\t\t\"a\" => { n = n + 1 }\n\t\tk if k == \"b\" => {\n\t\t\ts = k\n\t\t\tt = s\n\t\t}\n\t\t_ => {}\n\t}\n\tt = t\n\t\t|> Str.concat(\"!\")\n}>{n}</main>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    // Reports off (boink's tests only): no `arm` word, no `#` token.
    const off = try compile(a, src, .{ .file = "M.boink", .module = "M", .arm_reports = false }, &d);
    try std.testing.expect(std.mem.indexOf(u8, off.roc, "\"arm\"") == null and std.mem.indexOf(u8, off.roc, " #b") == null);
    // A leaf reads the model of the leaves before it: `t = s` reads `$boink_m.s`; the binder `k` stays.
    try std.testing.expect(std.mem.indexOf(u8, off.roc, "$boink_m = { ..$boink_m, s: k }\n\t\t\t\t\t$boink_m = { ..$boink_m, t: $boink_m.s }") != null);
    // The continued line is one leaf.
    try std.testing.expect(std.mem.indexOf(u8, off.roc, "$boink_m = boink_over_t($boink_m, |t| t\n") != null);
    const on = try compile(a, src, .{ .file = "M.boink", .module = "M" }, &d);
    const want = [_][]const u8{
        // The mask with the base bit first, then each run of a nested group sets its bit
        // before its first leaf; the pure act returns it with the model (V2, 15.1), and the
        // op's act (`boink_ab`) reports it.
        "var $boink_m = boink_m\n\t\t\tvar $boink_a = 1.U64\n",
        "\"a\" => {\n\t\t\t\t\t$boink_a = $boink_a.bitwise_or(2)\n\t\t\t\t\t$boink_m = boink_over_n(",
        "k if k == \"b\" => {\n\t\t\t\t\t$boink_a = $boink_a.bitwise_or(4)\n\t\t\t\t\t$boink_m = { ..$boink_m, s: k }",
        "\t\t\t($boink_m, $boink_a)\n",
        "Ctx.edit!(boink_cx(boink_c.block), \"arm\", boink_a.to_str())",
        // Static set, base (`t`), arm 0 (`n`), arm 1 (`s t`).
        "b: \"7 #b4 #1 #6\"",
    };
    for (want) |w| if (std.mem.indexOf(u8, on.roc, w) == null) {
        std.debug.print("missing: {s}\n---\n{s}\n", .{ w, on.roc });
        return error.TestUnexpectedResult;
    };
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, on.roc, "\"arm\""));
}

fn expectIn(hay: []const u8, want: []const []const u8, not: []const []const u8) !void {
    for (want) |w| if (std.mem.indexOf(u8, hay, w) == null) {
        std.debug.print("missing: {s}\n---\n{s}\n", .{ w, hay });
        return error.TestUnexpectedResult;
    };
    for (not) |w| if (std.mem.indexOf(u8, hay, w) != null) {
        std.debug.print("unwanted: {s}\n---\n{s}\n", .{ w, hay });
        return error.TestUnexpectedResult;
    };
}

test "V2: reports by default; pure acts return their mask, the base report of an edit act, explain arm lines" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { n : I64, s : Str, xs : List(Str) }\n</script>\n";
    // A pure act with arms and one with none: the pure table returns the mask (0: no arm),
    // the view's handler drops it (`TestHost` runs it), the op's act reports it.
    {
        const src = head ++ "<main><b onclick={|_| if n > 1 { n = 0 } else { s = \"x\" }}>a</b><i onclick={|_| n = n + 1}>b</i>{n}{s}</main>";
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        const out = try compile(a, src, .{ .file = "M.boink", .module = "M" }, &d);
        try expectIn(out.roc, &.{
            "boink_acts : U64, Model, List(U64), U64, Str -> (Model, U64)",
            "\t\t\t($boink_m, $boink_a)\n",
            "\t\t\t($boink_m, 0)\n",
            "Pure(|boink_m, boink_env, boink_d, boink_ev| boink_acts(boink_i, boink_m, boink_env, boink_d, boink_ev).0)",
            "(boink_m, boink_a) = boink_acts(boink_i, Box.unbox(boink_c.model), boink_c.env, 0, boink_c.ev)\n\tif boink_a != 0 {\n\t\tCtx.edit!(boink_cx(boink_c.block), \"arm\", boink_a.to_str())",
            "act: boink_ab(boink_o.i, boink_cx)",
            "b: \"3 #b0 #1 #2\", i: 0, j: 0 }",
            // The act with no arm has no token.
            "b: \"1\", i: 1, j: 0 }",
        }, &.{ "boink_acts_with", "boink_on_with", "Ctx.edit!(boink_ctx" });
        const ex = try compile(a, src, .{ .file = "M.boink", .module = "M", .explain = .text }, &d);
        try expectIn(ex.explain, &.{
            "M.boink:4:23  handler  click, no list  writes n s\nM.boink:4:23  rest  writes nothing\n",
            "M.boink:4:34  arm 0  writes n\n",
            "M.boink:4:49  arm 1  writes s\n",
        }, &.{"  run  "});
        // Reports off: the module of HEAD (no mask, no token).
        const off = try compile(a, src, .{ .file = "M.boink", .module = "M", .arm_reports = false }, &d);
        try expectIn(off.roc, &.{ "boink_acts : U64, Model, List(U64), U64, Str -> Model", "act: boink_ab(boink_o.i)" }, &.{ "(Model, U64)", " #b", "$boink_a" });
    }
    // No act with arms: the pure table returns the model only.
    {
        const src = head ++ "<main><i onclick={|_| n = n + 1}>b</i>{n}</main>";
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        const out = try compile(a, src, .{ .file = "M.boink", .module = "M" }, &d);
        try expectIn(out.roc, &.{ "boink_acts : U64, Model, List(U64), U64, Str -> Model", "Pure(|boink_m, boink_env, boink_d, boink_ev| boink_acts(boink_i, boink_m, boink_env, boink_d, boink_ev))", "act: boink_ab(boink_o.i)" }, &.{ "(Model, U64)", "$boink_a" });
    }
    // An act with a `Ctx` reports its mask itself, at its end.
    {
        const src = head ++ "<main><i onclick={|_, ctx| if n > 0 { ctx.log!(\"x\"); n = 0 }}>b</i>{n}</main>";
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        const out = try compile(a, src, .{ .file = "M.boink", .module = "M" }, &d);
        try expectIn(out.roc, &.{ "\t\t\tCtx.edit!(boink_ctx, \"arm\", $boink_a.to_str())\n\t\t\t$boink_m\n", "b: \"1 #b0 #1\", i: 0, j: 1 }" }, &.{"(Model, U64)"});
    }
    // An act with a reported edit and no arm: the base report and `#b` (the engine trusts
    // "no edit report" only after it, 3.4).
    {
        const src = head ++ "<main><i onclick={|_| xs = xs.append(s)}>b</i>{#each xs as x (x)}<p>{x}</p>{/each}</main>";
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        const out = try compile(a, src, .{ .file = "M.boink", .module = "M" }, &d);
        try expectIn(out.roc, &.{ "var $boink_m = boink_m\n\t\t\tCtx.edit!(boink_ctx, \"arm\", \"1\")\n", " #b" }, &.{"$boink_a"});
    }
}

test "one edit list per handler (ED1b): the first list in source order keeps its `=` and its reports; another list's edits are plain writes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nRow : { id : U64 }\nModel : { rows : List(Row), items : List(Row), n : U64 }\n</script>\n<main><b onclick={|_| { ";
    const tail = " }}>b</b>{#each rows as r (r.id)}<p>{r.id}</p>{/each}{#each items as t (t.id)}<i>{t.id}</i>{/each}</main>";
    const Case = struct { body: []const u8, list: []const u8, want: []const []const u8, not: []const []const u8 };
    const cases = [_]Case{
        // `items` first: it keeps `=` and its swap report; the append to `rows` has no report.
        .{ .body = "items = items.swap(0, 2); rows = rows.append({ id: n }); n = n + 1", .list = "=items", .want = &.{"Ctx.edit!(boink_ctx, \"swap\""}, .not = &.{ "=rows", "Ctx.edit!(boink_ctx, \"append\"" } },
        // `rows` first: it keeps `=` and its append report; the swap of `items` keeps its bounds check, with no report.
        .{ .body = "rows = rows.append({ id: n }); items = items.swap(0, 2); n = n + 1", .list = "=rows", .want = &.{ "Ctx.edit!(boink_ctx, \"append\"", "boink_edited(items.swap(" }, .not = &.{ "=items", "Ctx.edit!(boink_ctx, \"swap\"" } },
        // One list: unchanged.
        .{ .body = "rows = rows.append({ id: n }); n = n + 1", .list = "=rows", .want = &.{"Ctx.edit!(boink_ctx, \"append\""}, .not = &.{"=items"} },
    };
    for (cases) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, c.body, tail });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        const out = compile(a, src, .{ .file = "M.boink", .module = "M" }, &d) catch |e| {
            std.debug.print("{s}\n{s}\n", .{ c.body, d.out.items });
            return e;
        };
        expectIn(out.roc, c.want, c.not) catch |e| {
            std.debug.print("body: {s}\n", .{c.body});
            return e;
        };
        // The event's labels have exactly one `=` (`click =items rows n`), and the act has one
        // edit report besides the base report `arm`.
        const at = std.mem.indexOf(u8, out.roc, "a: \"click ") orelse return error.TestUnexpectedResult;
        const ev = out.roc[at + 4 ..][0..std.mem.indexOfScalar(u8, out.roc[at + 4 ..], '"').?];
        const reports = std.mem.count(u8, out.roc, "Ctx.edit!(boink_ctx, \"") - std.mem.count(u8, out.roc, "Ctx.edit!(boink_ctx, \"arm\"");
        if (std.mem.count(u8, ev, "=") != 1 or std.mem.indexOf(u8, ev, c.list) == null or reports != 1) {
            std.debug.print("body: {s}\nevent {s}, reports {d}; want one {s} and one report in:\n{s}\n", .{ c.body, ev, reports, c.list, out.roc });
            return error.TestUnexpectedResult;
        }
    }
}

test "V2: two field writes to one item are one item update (2f), with the field write set" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nT : { id : U64, title : Str, draft : Str, editing : Bool }\nModel : { ts : List(T) }\nf : T -> Str\nf = |x| x.title\n</script>\n<ul>{#each ts as t (t.id)}<li oninput={|e| ";
    const tail = "}>{t.title}{t.draft}{t.editing}</li>{/each}</ul>";
    const Case = struct { body: []const u8, want: []const []const u8, not: []const []const u8 };
    const cases = [_]Case{
        // Fused: the second reads `t.title`, which the first does not write.
        .{ .body = "if e == \"Escape\" { t.editing = Bool.False; t.draft = t.title }", .want = &.{"$boink_m = boink_over_0($boink_m, boink_env, boink_d, |t| { ..t, editing: Bool.False, draft: t.title })\n"}, .not = &.{"|t| { ..t, editing: Bool.False }"} },
        // Three on lines of their own.
        .{ .body = "t.editing = Bool.False\n\tt.draft = \"\"\n\tt.title = e", .want = &.{"|t| { ..t, editing: Bool.False, draft: \"\", title: e })"}, .not = &.{} },
        // Not fused: the second reads the field the first wrote.
        .{ .body = "t.draft = e; t.title = t.draft", .want = &.{ "|t| { ..t, draft: e })", "|t| { ..t, title: t.draft })" }, .not = &.{} },
        // Not fused: the same field twice; a local between them; the item whole.
        .{ .body = "t.draft = e; t.draft = \"x\"", .want = &.{ "|t| { ..t, draft: e })", "|t| { ..t, draft: \"x\" })" }, .not = &.{} },
        .{ .body = "t.draft = e\n\tk = 1\n\tt.title = e", .want = &.{ "|t| { ..t, draft: e })", "|t| { ..t, title: e })" }, .not = &.{} },
        .{ .body = "t.draft = e; t.title = f(t)", .want = &.{ "|t| { ..t, draft: e })", "|t| { ..t, title: f(t) })" }, .not = &.{} },
    };
    for (cases) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, c.body, tail });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        const out = compile(a, src, .{ .file = "M.boink", .module = "M" }, &d) catch |e| {
            std.debug.print("{s}\n{s}\n", .{ c.body, d.out.items });
            return e;
        };
        expectIn(out.roc, c.want, c.not) catch |e| {
            std.debug.print("body: {s}\n", .{c.body});
            return e;
        };
    }
    // The write set stays the fields: the arm of the fused writes has their two bits.
    const src = try std.mem.concat(a, u8, &.{ head, cases[0].body, tail });
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const ex = try compile(a, src, .{ .file = "M.boink", .module = "M", .explain = .text }, &d);
    try expectIn(ex.explain, &.{"arm 0  writes ts[].editing ts[].draft\n"}, &.{});
}

test "handler bodies (R1): statement starts and the record rule (3.2)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nModel : { n : I64, p : { x : I64, y : I64 } }\n</script>\n";
    const Case = struct { body: []const u8, leaves: usize, runs: usize };
    const cases = [_]Case{
        .{ .body = "n = 1; n = n + 1", .leaves = 2, .runs = 1 },
        .{ .body = "n = n\n+ 1\nn = n\n\t.add(1)", .leaves = 2, .runs = 1 },
        .{ .body = "if p == { x: 0, y: 0 } { n = 1 } else { p.x = 2 }", .leaves = 2, .runs = 2 },
        .{ .body = "x = 3\nn = x\ndbg n\np.y = x", .leaves = 2, .runs = 1 },
        .{ .body = "for i in [1, 2] { n = n + i }\nn = 0", .leaves = 2, .runs = 2 },
        .{ .body = "n = if n > 1 1\n\telse 2", .leaves = 1, .runs = 1 },
    };
    for (cases) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, "<b onclick={|_| ", c.body, "}>x</b>" });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        var sc_scope: Gen = .{ .a = a, .src = src, .opts = .{ .file = "M.boink", .module = "M" }, .diag = &d };
        sc_scope.fields = try a.dupe(parse.Field, &.{ .{ .name = "n", .ty = "I64" }, .{ .name = "p", .ty = "{ x : I64, y : I64 }" } });
        var ep: u32 = 0;
        const start: u32 = @intCast(std.mem.indexOf(u8, src, "|_| ").? + 4);
        const end: u32 = @intCast(std.mem.lastIndexOf(u8, src, "}>x").?);
        const toks = try lex.lexAll(a, src, start, end, &ep);
        const body = try sc_scope.classify(src, toks, true, start, end);
        std.testing.expectEqual(c.leaves, body.leaves.len) catch |e| {
            std.debug.print("leaves of: {s}\n", .{c.body});
            return e;
        };
        std.testing.expectEqual(c.runs, body.runs.len) catch |e| {
            std.debug.print("runs of: {s}\n", .{c.body});
            return e;
        };
    }
}

test "windowed list (LW3): the lowering from the schema's `window` entry; the target and place errors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // A macOS-like `lift` entry: a `gap` spacer with a rows hole, no suffix, no fillers, no
    // pin, a `list` parent. The lowering follows the entry: no `px`, no filler each, no
    // focus handlers.
    const rows_schema: Schema = comptime schemam.resolve(.{
        .name = "test",
        .window = .{
            .spacers = &.{.{ .tag = "gap", .hole = 11, .name = "rows" }},
            .scroll = "moved",
            .parents = &.{"list"},
            .types = &.{"Lift.Window"},
            .doc = "d",
        },
    });
    const head = "<script lang=\"roc\">\nRow : { id : U64, name : Str }\nModel : { rows : List(Row), win : Lift.Window }\n</script>\n";
    const src = head ++ "<list>{#each rows as r (r.id) window={win}}<item>{r.name}</item>{/each}</list>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &rows_schema }, &d);
    for ([_][]const u8{
        "\"list\",\n\t\t[boink_on(\"moved\", 20, 0)],",
        "View.node(\"gap\", [Hole(11, \"rows\", boink_t(0))], [])",
        "Lift.window_top(boink_m.rows, boink_m.win, |r| boink_str(r.id)).to_str()",
        "Lift.window_keys(boink_m.rows, boink_m.win, |r| boink_str(r.id))",
        "Lift.window_gap(boink_env, boink_d, boink_m.win).to_str()",
        "{ ..boink_m, win: Lift.window_scrolled(boink_m.win, boink_ev) }",
    }) |n|
        if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
    for ([_][]const u8{ "px", "window_fill_keys", "window_pinned", "focusin" }) |n| try std.testing.expect(std.mem.indexOf(u8, out.roc, n) == null);
    // The parent must be in `parents`.
    const s2 = head ++ "<div>{#each rows as r (r.id) window={win}}<item>{r.name}</item>{/each}</div>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = s2 };
    try std.testing.expectError(error.Reported, compile(a, s2, .{ .file = "M.boink", .module = "M", .schema = &rows_schema }, &d2));
    try std.testing.expectEqualStrings("WINDOW PLACE", d2.items.items[0].title);
    try std.testing.expectEqualStrings("On test a windowed each is the only child of a `<list>`, not of `<div>`.", d2.items.items[0].body);
    // A schema with no `window` entry.
    const none: Schema = comptime schemam.resolve(.{ .name = "plain" });
    var d3: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &none }, &d3));
    try std.testing.expectEqualStrings("WINDOW TARGET", d3.items.items[0].title);
    try std.testing.expectEqualStrings("The plain schema has no windowed list: `window=` needs a frontend schema with a `window` entry (docs/BOINK_SCHEMA.md 22).", d3.items.items[0].body);
    // html: no each is stored, no drop self, the spacers and fillers in px.
    const s4 = head ++ "<div>{#each rows as r (r.id) window={win}}<p onclick={|_| drop(r)}>{r.name}</p>{/each}</div>";
    var d4: Diag = .{ .gpa = a, .file = "M.boink", .src = s4 };
    const o4 = try compile(a, s4, .{ .file = "M.boink", .module = "M" }, &d4);
    for ([_][]const u8{ "boink_on(\"click\", 0, 0)", "Lift.window_fill_keys(", "\"0px\"", "boink_on(\"focusin\", 20, 2)" }) |n|
        if (std.mem.indexOf(u8, o4.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, o4.roc });
            return error.TestUnexpectedResult;
        };
    try std.testing.expect(std.mem.indexOf(u8, o4.roc, "c: 7, n: 1, a: \"=\"") == null and std.mem.indexOf(u8, o4.roc, "boink_range") == null);
}

test "windowed list (LW5): mode `host` (dvui) lowers a plain keyed each after the place checks" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nRow : { id : U64, name : Str }\nModel : { rows : List(Row), win : Lift.Window }\n</script>\n";
    const src = head ++ "<window><scroll>{#each rows as r (r.id) window={win}}<label>{r.name}</label>{/each}</scroll></window>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui, .explain = .text }, &d);
    // A stored keyed each (the range keys of a plain each); the type's module is imported.
    for ([_][]const u8{ "import core.Lift\n", "boink_range(boink_m.rows, boink_env, boink_d).map(|r| boink_str(r.id))", "Each(boink_k(0)" }) |n|
        if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
    // No part of the `lift` lowering: no helper, no handler, no write of the window.
    for ([_][]const u8{ "Lift.window_", "boink_on(", "win:" }) |n| try std.testing.expect(std.mem.indexOf(u8, out.roc, n) == null);
    try std.testing.expect(std.mem.indexOf(u8, out.explain, "window  win: mode host, the dvui host culls the rows in <scroll>; nothing writes win") != null);
    // The place checks of the entry hold: a parent in `parents`, the only child.
    const bad = [_]struct { body: []const u8, text: []const u8 }{
        .{ .body = "<window>{#each rows as r (r.id) window={win}}<label>{r.name}</label>{/each}</window>", .text = "On dvui a windowed each is the only child of a `<scroll>`, `<column>` or `<row>`, not of `<window>`." },
        .{ .body = "<window><scroll><label>top</label>{#each rows as r (r.id) window={win}}<label>{r.name}</label>{/each}</scroll></window>", .text = "A windowed each is the only child of its parent element (white space and `{@const}` aside): the spacers size from the top of the scroll box." },
    };
    for (bad) |c| {
        const s = try std.mem.concat(a, u8, &.{ head, c.body });
        var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = s };
        try std.testing.expectError(error.Reported, compile(a, s, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d2));
        try std.testing.expectEqualStrings("WINDOW PLACE", d2.items.items[0].title);
        try std.testing.expectEqualStrings(c.text, d2.items.items[0].body);
    }
}

test "windowed list (LW6): `keep_if` with `window=`: the kept plan helpers in mode `lift`, the plain keep each in mode `host`" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nRow : { id : U64, name : Str, n : I64 }\nModel : { rows : List(Row), win : Lift.Window, lo : I64 }\n</script>\n";
    // html: each plan hole binds the filter and calls the kept helper; the filter's field is in its read set.
    const src = head ++ "<div>{#each rows.keep_if(|x| x.n >= lo) as r (r.id) window={win}}<p>{r.name}</p>{/each}</div>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .explain = .text }, &d);
    for ([_][]const u8{
        "boink_keep = |x| x.n >= lo",
        "Lift.window_kept_top(boink_m.rows, boink_keep, boink_m.win, |r| boink_str(r.id))",
        "Lift.window_kept_fill_keys(boink_m.rows, boink_keep, boink_m.win, |r| boink_str(r.id))",
        "Lift.window_kept_keys(boink_m.rows, boink_keep, boink_m.win, |r| boink_str(r.id))",
        "Lift.window_kept_bottom(boink_m.rows, boink_keep, boink_m.win, |r| boink_str(r.id))",
        "Lift.window_pinned(boink_m.win, boink_str(r.id), boink_env.get(boink_d) ?? 0)",
    }) |n|
        if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
    for ([_][]const u8{ "Lift.window_keys(", "Lift.window_top(", "Lift.window_bottom(", "Lift.window_fill_keys(" }) |n| try std.testing.expect(std.mem.indexOf(u8, out.roc, n) == null);
    try std.testing.expect(std.mem.indexOf(u8, out.explain, "keys  window keys  reads win lo rows") != null);
    // dvui (mode `host`): the plain keyed each over the kept items, as without `window=`.
    const dsrc = head ++ "<window><scroll>{#each rows.keep_if(|x| x.n >= lo) as r (r.id) window={win}}<label>{r.name}</label>{/each}</scroll></window>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = dsrc };
    const o2 = try compile(a, dsrc, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d2);
    try std.testing.expect(std.mem.indexOf(u8, o2.roc, "boink_m.rows.fold_with_index([], |boink_acc, r, boink_at| if (boink_keep(r))") != null);
    try std.testing.expect(std.mem.indexOf(u8, o2.roc, "Lift.window_") == null);
    // An index with `keep_if` stays an error with `window=` (5.12).
    const isrc = head ++ "<div>{#each rows.keep_if(|x| x.n >= lo) as r, i (r.id) window={win}}<p>{i}</p>{/each}</div>";
    var d3: Diag = .{ .gpa = a, .file = "M.boink", .src = isrc };
    try std.testing.expectError(error.Reported, compile(a, isrc, .{ .file = "M.boink", .module = "M" }, &d3));
    try std.testing.expectEqualStrings("EACH", d3.items.items[0].title);
}

test "component settle (AW6.3a, D1): every component's `ops` takes the settle; the parent passes its own" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // A component with no await and no component: it names the settle `_boink_settle!`.
    const child = "<script lang=\"roc\" component>\nBinds : { count : I64 }\n\nProps : { label : Str }\n</script>\n<b>{label}: {count}</b>";
    var d: Diag = .{ .gpa = a, .file = "Counter.boink", .src = child };
    const c = try compile(a, child, .{ .file = "Counter.boink", .module = "Counter", .schema = &schemam.html }, &d);
    try std.testing.expect(std.mem.indexOf(u8, c.roc, "boink_template = |boink_step, boink_props, boink_cx, boink_st, _boink_settle!| boink_list(boink_step, boink_props, boink_spec_0, boink_cx, boink_st)\n") != null);
    // markup.zig finds a component module by this line start.
    try std.testing.expect(std.mem.indexOf(u8, c.roc, "\nboink_template = |boink_step, boink_props") != null);
    // A template that uses it: its `ops` names the settle and gives it to the component's `ops`.
    const parent = "<script lang=\"roc\">\nimport Counter\nModel : { total : I64, n : U64 }\n</script>\n<main><p>{n}</p><Counter bind:count={total} label=\"T\" /></main>";
    var d2: Diag = .{ .gpa = a, .file = "P.boink", .src = parent };
    const p = try compile(a, parent, .{ .file = "P.boink", .module = "P", .schema = &schemam.html }, &d2);
    for ([_][]const u8{
        "boink_template = |boink_cx, boink_settle!| Template.{ ops: boink_list(boink_spec_0, boink_cx, boink_stubs({}), boink_settle!), gates: [] }",
        "boink_comp = |boink_n, boink_cx, boink_st, boink_settle!|",
        "boink_a.concat(boink_comp(boink_o.i, boink_cx, boink_st, boink_settle!))",
        "0 => Counter.ops(0, { count: boink_bind_0_count, label: boink_prop_0_label }, boink_cx, boink_st, boink_settle!)",
    }) |n| if (std.mem.indexOf(u8, p.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, p.roc });
        return error.TestUnexpectedResult;
    };
    // A component that uses a component passes the settle of its own `ops` on.
    const mid = "<script lang=\"roc\" component>\nimport Counter\nBinds : { total : I64 }\n</script>\n<div><Counter bind:count={total} label=\"T\" /></div>";
    var d3: Diag = .{ .gpa = a, .file = "Mid.boink", .src = mid };
    const m = try compile(a, mid, .{ .file = "Mid.boink", .module = "Mid", .schema = &schemam.html }, &d3);
    for ([_][]const u8{
        "boink_template = |boink_step, boink_props, boink_cx, boink_st, boink_settle!| boink_list(boink_step, boink_props, boink_spec_0, boink_cx, boink_st, boink_settle!)",
        "boink_comp = |boink_step, boink_props, boink_n, boink_cx, boink_st, boink_settle!|",
        "boink_comp(boink_step, boink_props, boink_o.i, boink_cx, boink_st, boink_settle!)",
        "boink_cx, boink_st, boink_settle!)\n",
    }) |n| if (std.mem.indexOf(u8, m.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, m.roc });
        return error.TestUnexpectedResult;
    };
    // A template with no component and no await keeps `_boink_settle!`.
    const plain = "<script lang=\"roc\">\nModel : { n : U64 }\n</script>\n<p>{n}</p>";
    var d4: Diag = .{ .gpa = a, .file = "Q.boink", .src = plain };
    const q = try compile(a, plain, .{ .file = "Q.boink", .module = "Q", .schema = &schemam.html }, &d4);
    try std.testing.expect(std.mem.indexOf(u8, q.roc, "boink_template = |boink_cx, _boink_settle!|") != null);
}

test "route files (RT2): a page or layout is a component with the router's names, its handlers may take the root's `Ctx`, and its names do not clash" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const page: Route = .{ .role = .page, .params = "{ id : U64 }", .layouts = &.{ .{ .name = "root", .module = "RoutesLayout" }, .{ .name = "posts", .module = "RoutesPostsLayout" } } };
    const layout: Route = .{ .role = .layout };
    const model = "<script lang=\"roc\">\nModel : { likes : I64, tags : List(Str) }\n</script>\n<script module lang=\"roc\">\ninit : { id : U64 } -> Model\ninit = |_| { likes: 0, tags: [] }\n</script>\n";
    const Bad = struct { src: []const u8, r: Route = page, title: []const u8, text: []const u8, at: []const u8 };
    for ([_]Bad{
        // NAME CLASH: a field and a name the router gives, or the state of a layout above.
        .{ .src = "<script lang=\"roc\">\nModel : { route : Str }\n</script>\n<script module lang=\"roc\">\ninit = |_| { route: \"\" }\n</script>\n<p>{route}</p>", .title = "NAME CLASH", .text = "`route` is a field of `Model` and the name of the current route (`route : Route`), which the router gives every page: rename the field.", .at = "route :" },
        .{ .src = "<script lang=\"roc\">\nModel : { params : Str }\n</script>\n<script module lang=\"roc\">\ninit = |_| { params: \"\" }\n</script>\n<p>{params}</p>", .title = "NAME CLASH", .text = "`params` is a field of `Model` and the name of the parameters of its route (`params`), which the router gives every page: rename the field.", .at = "params :" },
        .{ .src = "<script lang=\"roc\">\nModel : { nav : Str }\n</script>\n<script module lang=\"roc\">\ninit = |_| { nav: \"\" }\n</script>\n<p>{nav}</p>", .r = layout, .title = "NAME CLASH", .text = "`nav` is a field of `Model` and the name of the navigation state (`nav : Router.Nav`), which the router gives every layout: rename the field.", .at = "nav :" },
        .{ .src = "<script lang=\"roc\">\nModel : { posts : Str }\n</script>\n<script module lang=\"roc\">\ninit = |_| { posts: \"\" }\n</script>\n<p>{posts}</p>", .title = "NAME CLASH", .text = "`posts` is a field of `Model` and the state of the layout `RoutesPostsLayout` above this page: rename the field.", .at = "posts :" },
        .{ .src = "<script lang=\"roc\">\nx = 1\n</script>\n<p>{x}</p>", .r = .{ .role = .page, .layouts = &.{ .{ .name = "auth", .module = "RoutesAuthLayout" }, .{ .name = "auth", .module = "RoutesAdminAuthLayout" } } }, .title = "NAME CLASH", .text = "Two layouts above this page have the state name `auth` (`RoutesAuthLayout` and `RoutesAdminAuthLayout`): rename the directory of one.", .at = "\nx = 1" },
        .{ .src = "<script lang=\"roc\">\nx = 1\n</script>\n<p>{x}</p>", .r = .{ .role = .page, .params = "{ id : U64 }", .layouts = &.{.{ .name = "params", .module = "RoutesParamsLayout" }} }, .title = "NAME CLASH", .text = "The layout `RoutesParamsLayout` above this page has the state name `params`, the name of the parameters of its route (`params`): rename its directory.", .at = "\nx = 1" },
        .{ .src = "<script lang=\"roc\">\nnav = 1\n</script>\n<p>{nav}</p>", .title = "NAME CLASH", .text = "`nav` is a prop and a definition in `<script>`: rename one.", .at = "nav = 1" },
        // The script of a route file: not a component, its state is `Model`, no `Binds` or `Props`.
        .{ .src = "<script lang=\"roc\" component>\nBinds : { n : I64 }\n</script>\n<p>{n}</p>", .title = "PAGE", .text = "A page is not marked `component`: remove it from the `<script>`. Its state is its `Model`, which the router binds field by field.", .at = "\nBinds" },
        .{ .src = "<script lang=\"roc\">\nBinds : { n : I64 }\n</script>\n<p>{n}</p>", .title = "PAGE", .text = "`Binds` in a page: its state is its `Model`, which the router binds field by field, and the state of each layout above it is a name here. It has no other bindable props.", .at = "\nBinds" },
        .{ .src = "<script lang=\"roc\">\nProps : { n : I64 }\n</script>\n<p>{n}</p>", .title = "PAGE", .text = "`Props` in a page: its props are `params`, `route` and `nav`, which the router gives.", .at = "\nProps" },
        // `init` with a `Model`, in `<script module>`; `guard` there too.
        .{ .src = "<script lang=\"roc\">\nModel : { n : I64 }\n</script>\n<p>{n}</p>", .title = "PAGE", .text = "A page with a `Model` has `init` in its `<script module>`, which makes its state: `init : { id : U64 } -> Model`.", .at = "\nModel" },
        .{ .src = "<script lang=\"roc\">\nModel : { n : I64 }\n</script>\n<p>{n}</p>", .r = layout, .title = "LAYOUT", .text = "A layout with a `Model` has `init` in its `<script module>`, which makes its state: `init : Str -> Model`.", .at = "\nModel" },
        .{ .src = "<script module lang=\"roc\">\ninit = |_| {}\n</script>\n<p>x</p>", .title = "PAGE", .text = "`init` makes the state of a page, and this one has no `Model`: remove `init`, or declare `Model : { ... }` in its `<script>`.", .at = "init =" },
        .{ .src = "<script lang=\"roc\">\nguard = |_, _| Show\n</script>\n<p>x</p>", .title = "PAGE", .text = "`guard` goes in the `<script module>` of a page: the router calls it from outside, as `Module.guard`.", .at = "guard =" },
        // Slots: a layout renders `children`, a page none.
        .{ .src = "<div>{@render children()}</div>", .title = "PAGE", .text = "`children` is not a snippet of this page, and a page has no slots: only a layout renders the pages below it, with `{@render children()}`.", .at = "{@render" },
        .{ .src = "<div>x</div>", .r = layout, .title = "LAYOUT", .text = "A layout renders the pages below it with `{@render children()}`: this one has none, so no page would show.", .at = "<div>" },
        .{ .src = "<div>{@render side()}{@render children()}</div>", .r = layout, .title = "LAYOUT", .text = "A layout has one slot, the pages below it: `{@render children()}`. `side` is not a snippet of this layout.", .at = "{@render side" },
        // `ctx.at` in a route file names its fields and the layouts' names.
        .{ .src = model ++ "<button onclick={|_, ctx| ctx.at(params).run!(|_io, _w| Ok({}))}>x</button>", .title = "PLACE", .text = "`params` is not a field of this page's `Model` or the name of a layout above it: in a page, `ctx` is the root's, so `ctx.at` names `likes`, `tags`, `root` and `posts`.", .at = "params)" },
        .{ .src = model ++ "<ul>{#each tags as t (t)}<li onclick={|_, ctx| ctx.at(t).run!(|_io, _w| Ok({}))}>{t}</li>{/each}</ul>", .title = "PLACE", .text = "`t` is not a field of this page's `Model` or the name of a layout above it: in a page, `ctx` is the root's, so `ctx.at` names `likes`, `tags`, `root` and `posts`.", .at = "t).run" },
    }) |c| {
        var d: Diag = .{ .gpa = a, .file = "P.boink", .src = c.src };
        if (compile(a, c.src, .{ .file = "P.boink", .module = "P", .schema = &schemam.html, .route = c.r }, &d)) |_| {} else |e| switch (e) {
            error.Reported => {},
            else => return e,
        }
        if (d.items.items.len == 0) {
            std.debug.print("no error for:\n{s}\n", .{c.src});
            return error.TestUnexpectedResult;
        }
        const m = d.items.items[0];
        std.testing.expectEqualStrings(c.title, m.title) catch |e| {
            std.debug.print("for:\n{s}\n{s}\n", .{ c.src, m.body });
            return e;
        };
        try std.testing.expectEqualStrings(c.text, m.body);
        try std.testing.expectEqual(std.mem.indexOf(u8, c.src, c.at).?, m.pos);
    }
    // A page: the router's props and the layouts' binds are names; a handler with the root's
    // `Ctx` (here in an item too) is an act with the `Ctx` whose mode is masked by the binds it
    // writes; `ctx.at` writes through the bind's `Scope`, its token relative to the use's base.
    const src = model ++ "<div><h1>{params.id} {nav.url} {root.user}</h1>" ++
        "<b onclick|shape={|_, ctx| { ctx.log!(\"x\"); tags = tags.append(\"t\") }}>a</b>" ++
        "<i onclick={|_, ctx| ctx.at(likes, user: root.user).run!(|_io, _w| Ok({}))}>b</i>" ++
        "<ul>{#each tags as t (t)}<li onclick={|_, ctx| Router.push!(ctx, t)}>{t}</li>{/each}</ul></div>";
    var d: Diag = .{ .gpa = a, .file = "P.boink", .src = src };
    const out = try compile(a, src, .{ .file = "P.boink", .module = "P", .schema = &schemam.html, .route = page }, &d);
    for ([_][]const u8{
        "import RoutesLayout\nimport RoutesPostsLayout\nimport core.Router\n",
        "boink_on_with(boink_step, boink_props, \"click tags\", U8.bitwise_and(4, boink_props.tags.modes).to_u16(), 0)",
        "boink_on_with(boink_step, boink_props, \"click >likes >root.user\", 0, 1)",
        "boink_modes_with = |boink_props, boink_i|\n\tmatch boink_i {\n\t\t0 => boink_props.tags.modes\n\t\t_ => 7\n",
        "if (boink_o.j == 1) boink_modes_with(boink_props, boink_o.i) else boink_modes(boink_props, boink_o.i)",
        "boink_at_0 = |boink_props, boink_env, boink_d, boink_t!| |boink_io|",
        "likes: Writer.of(boink_io, 0, Lens.new(|boink_s| (boink_props.likes.get)(boink_s, boink_env, boink_d), |boink_s, boink_f| (boink_props.likes.over)(boink_s, boink_env, boink_d, boink_f))),",
        "user: Writer.of(boink_io, 1, Lens.new(|boink_s| (boink_props.root.get)(boink_s, boink_env, boink_d).user, |boink_s, boink_f| (boink_props.root.over)(boink_s, boink_env, boink_d, |boink_v| { ..boink_v, user: boink_f(boink_v.user) }))),",
        "boink_ctx.run!(boink_at_0(boink_props, boink_env, boink_d, |_io, _w| Ok({})))",
        "Router.push!(boink_ctx, boink_item_0(",
        "boink_on_with = |boink_step, boink_props, boink_event, boink_mode, boink_i| On(boink_event, boink_mode, With(",
        "Box.box(boink_acts_with!(boink_o.i, boink_step, boink_props, Box.unbox(boink_c.model), boink_c.env, 0, boink_c.ev, boink_cx(boink_c.block)))",
    }) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    try std.testing.expectEqual(RouteFns{ .model = true, .init = true, .guard = false }, out.route);
    // A component that is not a route file keeps pure handlers.
    const comp = "<script lang=\"roc\" component>\nBinds : { n : I64 }\n</script>\n<button onclick={|_, ctx| ctx.log!(\"x\")}>{n}</button>";
    var d2: Diag = .{ .gpa = a, .file = "C.boink", .src = comp };
    try std.testing.expectError(error.Reported, compile(a, comp, .{ .file = "C.boink", .module = "C", .schema = &schemam.html }, &d2));
    try std.testing.expectEqualStrings("COMPONENT", d2.items.items[0].title);
}

test "component binds (CB1): `model` and `model=` are refused in a component; a handler's labels and write modes come from the binds it writes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Bad = struct { src: []const u8, text: []const u8, at: []const u8 };
    const binds = "<script lang=\"roc\" component>\nBinds : { n : I64, k : I64 }\n</script>\n";
    for ([_]Bad{
        .{ .src = binds ++ "<button onclick={|_| model = { n: 0, k: 0 }}>x</button>", .text = "`model` in a component: a component has no model. Read and write its bindable props by name (`n` and `k`).", .at = "model =" },
        .{ .src = binds ++ "<p>{model.n}</p>", .text = "`model` in a component: a component has no model. Read and write its bindable props by name (`n` and `k`).", .at = "model.n" },
        .{ .src = "<script lang=\"roc\" component>\nProps : { label : Str }\n</script>\n<p>{model}</p>", .text = "`model` in a component: a component has no model, and this one declares no bindable props (`Binds : { ... }`).", .at = "model}" },
        .{ .src = "<script lang=\"roc\" component model=\"M\">\nM : { n : I64 }\n</script>\n<p>{n}</p>", .text = "`model=\"M\"` on a component script: a component has no model. Declare its bindable props in `Binds : { ... }` and read and write them by name.", .at = "<script" },
    }) |c| {
        var d: Diag = .{ .gpa = a, .file = "C.boink", .src = c.src };
        try std.testing.expectError(error.Reported, compile(a, c.src, .{ .file = "C.boink", .module = "C", .schema = &schemam.html }, &d));
        const m = d.items.items[0];
        try std.testing.expectEqualStrings("COMPONENT", m.title);
        try std.testing.expectEqualStrings(c.text, m.body);
        try std.testing.expectEqual(std.mem.indexOf(u8, c.src, c.at).?, m.pos);
    }
    // A handler that writes both binds names both, and its mode is masked by the `modes` of
    // both; one that writes `k` alone by those of `k`; mode 0 needs no mask.
    const src = binds ++ "<div><b onclick|shape={|_| n = n + 1; k = k + 1}>a</b><i onclick|shape={|_| k = 2}>b</i><u onclick={|_| n = 3}>c</u></div>";
    var d: Diag = .{ .gpa = a, .file = "C.boink", .src = src };
    const out = try compile(a, src, .{ .file = "C.boink", .module = "C", .schema = &schemam.html }, &d);
    for ([_][]const u8{
        "boink_on(boink_step, boink_props, \"click n k\", U8.bitwise_and(4, boink_props.n.modes.bitwise_and(boink_props.k.modes)).to_u16(), 0)",
        "boink_on(boink_step, boink_props, \"click k\", U8.bitwise_and(4, boink_props.k.modes).to_u16(), 1)",
        "boink_on(boink_step, boink_props, \"click n\", 0, 2)",
        "\t\t0 => boink_props.n.modes.bitwise_and(boink_props.k.modes)\n\t\t1 => boink_props.k.modes\n\t\t_ => 7\n",
        "$boink_m = (boink_props.k.over)($boink_m, boink_env, boink_d, |_| 2)",
        "$boink_m = (boink_props.n.over)($boink_m, boink_env, boink_d, |n| n + 1)",
    }) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    // A component without `Binds`: its handler writes nothing it can name, and its event stays
    // unlabelled.
    const bare = "<script lang=\"roc\" component>\nProps : { label : Str }\n</script>\n<button onclick={|_| {}}>{label}</button>";
    var d2: Diag = .{ .gpa = a, .file = "Bare.boink", .src = bare };
    const b = try compile(a, bare, .{ .file = "Bare.boink", .module = "Bare", .schema = &schemam.html }, &d2);
    try std.testing.expect(std.mem.indexOf(u8, b.roc, "\"click ") == null);
}

test "component use (CB1): a `Scope` for each bind, the props record, a named write base; a bind in an item and in a component; the errors of a bind" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nimport core.Io\nimport Field\nRow : { id : U64, name : Str, seen : Bool }\nModel : { draft : Str, seen : Bool, rows : List(Row), q : Str }\n\nlook! : Str, Io({}) => Try(List(Row), [Canceled])\nlook! = |q, _io| Ok([{ id: 1, name: q, seen: Bool.False }])\n</script>\n";
    const src = head ++ "<main><Field bind:value={draft} bind:touched={seen} label=\"N\" />{#each rows as r (r.id)}<Field bind:value={r.name} bind:touched={r.seen} label=\"R\" />{/each}</main>";
    var d: Diag = .{ .gpa = a, .file = "P.boink", .src = src };
    const out = try compile(a, src, .{ .file = "P.boink", .module = "P", .schema = &schemam.html }, &d);
    for ([_][]const u8{
        "boink_bind_0_value = { get: |boink_m, _boink_env, _boink_d| boink_m.draft, over: |boink_m, _boink_env, _boink_d, boink_f| boink_over_draft(boink_m, boink_f), modes: 7.U8 }",
        "boink_bind_1_touched = { get: |boink_m, boink_env, boink_d| boink_item_0(boink_m, boink_env, boink_d).seen, over: |boink_m, boink_env, boink_d, boink_f| boink_over_0(boink_m, boink_env, boink_d, |r| { ..r, seen: boink_f(r.seen) }), modes: 1.U8 }",
        "Keyed(\"\\u(2)value:/draft touched:/seen\", Field.view(0, { value: boink_bind_0_value, touched: boink_bind_0_touched, label: boink_prop_0_label }))",
        "Keyed(\"\\u(2)value:/rows[].name touched:/rows[].seen\", Field.view(1, { value: boink_bind_1_value, touched: boink_bind_1_touched, label: boink_prop_1_label }))",
    }) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    // In a component: the binds of a use are its own binds, the base is relative, the helpers
    // take `step, props`, and `modes` is that of the bind its place is in.
    const comp = "<script lang=\"roc\" component>\nimport Field\nRow : { name : Str }\nBinds : { draft : Str, rows : List(Row) }\n</script>\n<div><Field bind:value={draft} />{#each rows as r (r.name)}<Field bind:value={r.name} />{/each}</div>";
    var dc: Diag = .{ .gpa = a, .file = "C.boink", .src = comp };
    const co = try compile(a, comp, .{ .file = "C.boink", .module = "C", .schema = &schemam.html }, &dc);
    for ([_][]const u8{
        "boink_bind_0_value = |_boink_step, boink_props| { get: |boink_m, boink_env, boink_d| (boink_props.draft.get)(boink_m, boink_env, boink_d), over: |boink_m, boink_env, boink_d, boink_f| (boink_props.draft.over)(boink_m, boink_env, boink_d, boink_f), modes: boink_props.draft.modes }",
        "modes: boink_props.rows.modes.bitwise_and(1) }",
        "Keyed(\"\\u(2)value:draft\", Field.view(boink_step, { value: boink_bind_0_value(boink_step, boink_props) }))",
        // The key reads `name`, so the token has the plain path, not the item label (IL1).
        "Keyed(\"\\u(2)value:rows.name\", Field.view(boink_step + 1, { value: boink_bind_1_value(boink_step, boink_props) }))",
    }) |n| if (std.mem.indexOf(u8, co.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, co.roc });
        return error.TestUnexpectedResult;
    };
    const Bad = struct { body: []const u8, title: []const u8, text: []const u8, at: []const u8 };
    for ([_]Bad{
        .{ .body = "<main><Field bind:value={draft.concat(\"x\")} /></main>", .title = "BIND", .text = "`bind:value` takes a path: a model field or an item, with fields after it (`row.c`).", .at = "draft.concat" },
        .{ .body = "<main><Field bind:value={look} /></main>", .title = "BIND", .text = "`bind:value` takes a path: a model field or an item, with fields after it (`row.c`).", .at = "look}" },
        .{ .body = "<main><Field bind:value={model} /></main>", .title = "BIND", .text = "`bind:value` takes a path: a model field or an item, with fields after it (`row.c`).", .at = "model}" },
        .{ .body = "<main><Field bind:value=\"draft\" /></main>", .title = "COMPONENT", .text = "`bind:value` on a component takes a path in braces: `bind:value={path}`.", .at = "bind:value" },
        // A modifier on `bind:` is MODIFIER at the parse (`checkMod`), as on a primitive.
        .{ .body = "<main><Field bind:value|shape={draft} /></main>", .title = "MODIFIER", .text = "Only a handler (`on...`) takes a mode modifier.", .at = "bind:value|shape" },
        .{ .body = "<main><Field class:on={seen} /></main>", .title = "COMPONENT", .text = "`class:on` on a component: a component takes `bind:name={path}` and props (`name=\"text\"`, `name={expr}`).", .at = "class:on" },
        .{ .body = "<main>{#await |io| look!(q, io) then hits}{#each hits as h (h.id)}<Field bind:value={h.name} />{/each}{/await}</main>", .title = "AWAIT EACH", .text = "`bind:value` writes `h`, an item of an `{#each}` over the value of an `{#await}` part", .at = "h.name" },
    }) |c| {
        const bsrc = try std.mem.concat(a, u8, &.{ head, c.body });
        var db: Diag = .{ .gpa = a, .file = "P.boink", .src = bsrc };
        _ = compile(a, bsrc, .{ .file = "P.boink", .module = "P", .schema = &schemam.html }, &db) catch |e| switch (e) {
            error.Reported => {
                const m = db.items.items[0];
                std.testing.expectEqualStrings(c.title, m.title) catch |x| {
                    std.debug.print("case {s}: {s}\n", .{ c.body, m.body });
                    return x;
                };
                std.testing.expect(std.mem.startsWith(u8, m.body, c.text)) catch |x| {
                    std.debug.print("case {s}: {s}\n", .{ c.body, m.body });
                    return x;
                };
                try std.testing.expectEqual(std.mem.indexOf(u8, bsrc, c.at).?, m.pos);
                continue;
            },
            else => return e,
        };
        std.debug.print("case {s}: no error\n", .{c.body});
        return error.TestUnexpectedResult;
    }
}

test "await component (AW6.3): a task reads state and a prop; the parts, the start and the tables take `scope, props`; parts read all; dvui too (AW6.3d)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // The root reads only `n`; the part reads the prop `label`, the part value and an item of
    // the state list `tags`, and has a pure handler and a drop.
    const head = "<script lang=\"roc\" component>\nimport core.Io\nBinds : { q : Str, n : U64, tags : List(Str) }\n\nProps : { label : Str }\n\nlook! : Str, Str, Io({}) => Try(Str, [Canceled])\nlook! = |q, label, _io| Ok(\"${label}${q}\")\n</script>\n";
    const src = head ++ "<div><b>{n}</b>{#await |io| look!(q, label, io)}<i>wait</i>{:then got}<p>{got} {label}<button onclick={|_| q = \"x\"}>again</button>{#each tags as t (t)}<em onclick={|_| drop(t)}>{t}</em>{/each}{#await |io| look!(got, label, io) then g2}<s>{g2}</s>{/await}</p>{/await}</div>";
    var d: Diag = .{ .gpa = a, .file = "Look.boink", .src = src };
    const out = try compile(a, src, .{ .file = "Look.boink", .module = "Look", .schema = &schemam.html, .explain = .text }, &d);
    for ([_][]const u8{
        // The task binds the state field and the prop at its start; the key has both (U2).
        "boink_task_0 = |_boink_step, boink_props, boink_m, boink_env, boink_d| {\n\tq = (boink_props.q.get)(boink_m, boink_env, boink_d)\n\tlabel = (boink_props.label)(boink_m, boink_env, boink_d)\n",
        "Str.inspect((q, label))",
        // Each use has its own start: a function of `scope, props`.
        "boink_await_0 = |boink_step, boink_props| boink_start(|boink_m, boink_env, boink_d| boink_task_0(boink_step, boink_props, boink_m, boink_env, boink_d), |boink_r| boink_part_0(boink_step, boink_props, boink_r), |_| View.text(\"\"))",
        "boink_await_0(boink_step, boink_props),\n",
        // A nested start in the part: `scope, props` and the outer value.
        "boink_task_1 = |_boink_step, boink_props, boink_v0, boink_m, boink_env, boink_d| {",
        "boink_start(|boink_m, boink_env, boink_d| boink_task_1(boink_step, boink_props, boink_v0, boink_m, boink_env, boink_d), |boink_r| boink_part_1(boink_step, boink_props, boink_v0, boink_r), |_| View.text(\"\"))",
        // The part's tables and view take them; no `/@part` root (AW14b: the part is bounded
        // under the use's write base, its root is in its await's scope).
        "boink_texts_p0 = |boink_i, boink_step, boink_props, boink_v0, boink_m, boink_env, boink_d|",
        "boink_part_0 = |boink_step, boink_props, boink_v0|\n\tView.el(",
        "TextOf(|boink_m, boink_env, boink_d| boink_texts_p0(",
        // Part handlers are masked by the modes of the binds they write; a drop (8) too; mode 0
        // needs no mask. Their write labels are relative (AW14 D2): the engine joins them to
        // the use's write base in the part.
        "On(\"click q\", 0, Pure(|boink_m, boink_env, boink_d, boink_ev| boink_acts_p0(0, boink_step, boink_props, boink_v0, boink_m, boink_env, boink_d, boink_ev)))",
        "On(\"click tags\", U8.bitwise_and(8, boink_props.tags.modes).to_u16(), Pure(|boink_m, boink_env, boink_d, boink_ev| boink_acts_p0(1, boink_step, boink_props, boink_v0, boink_m, boink_env, boink_d, boink_ev)))",
        // An item in the part is at `d + step` in the env.
        "boink_range((boink_props.tags.get)(boink_m, boink_env, boink_d), boink_env, boink_d + boink_step + 0)",
        "boink_env.get(boink_d + boink_step) ?? 0",
        // The op list: op 17 with `scope, props`, the settle of the component's `ops`.
        "boink_aw = |boink_step, boink_props, boink_j, boink_cx, boink_settle!| {",
        "0 => boink_await_0(boink_step, boink_props)",
        "act: boink_aw(boink_step, boink_props, boink_o.j, boink_cx, boink_settle!)",
        "boink_template = |boink_step, boink_props, boink_cx, boink_st, boink_settle!| boink_list(boink_step, boink_props, boink_spec_0, boink_cx, boink_st, boink_settle!)",
    }) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    // No `boink_start` annotation (a component names no root model).
    for ([_][]const u8{ "boink_start :", "boink_scope(\n\t\"/@part\"" }) |n| if (std.mem.indexOf(u8, out.roc, n) != null) {
        std.debug.print("unexpected {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    if (std.mem.indexOf(u8, out.explain, "scope  {:then} part  reads nothing (its root is in the scope of its `{#await}`") == null) {
        std.debug.print("explain:\n{s}\n", .{out.explain});
        return error.TestUnexpectedResult;
    }
    // With `key={q}` the root table reads no env index, the part does (an item of `tags`): the
    // rescan of AW3 leaves out the part arms' marks (`_step`).
    const ksrc = head ++ "<div><b>{n}</b>{#await |io| look!(q, label, io) key={q}}<i>wait</i>{:then got}<p>{got} {label}{#each tags as t (t)}<em>{t}</em>{/each}</p>{/await}</div>";
    var dk: Diag = .{ .gpa = a, .file = "Look.boink", .src = ksrc };
    const kout = try compile(a, ksrc, .{ .file = "Look.boink", .module = "Look", .schema = &schemam.html }, &dk);
    for ([_][]const u8{ "boink_texts = |boink_i, _boink_step, boink_props, boink_m, boink_env, boink_d|", "boink_texts_p0 = |boink_i, boink_step, boink_props, boink_v0, boink_m, boink_env, boink_d|" }) |n| if (std.mem.indexOf(u8, kout.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, kout.roc });
        return error.TestUnexpectedResult;
    };
    // On dvui (the view lowering, AW6.3d) a component's await compiles: the start is a
    // function of `scope, props` in the view. The await key reads a prop: no scope around it.
    const dsrc = head ++ "<column>{#await |io| look!(q, label, io) then s}<label>{s}</label>{/await}</column>";
    var d2: Diag = .{ .gpa = a, .file = "Look.boink", .src = dsrc };
    const dout = try compile(a, dsrc, .{ .file = "Look.boink", .module = "Look", .schema = &schemam.dvui }, &d2);
    for ([_][]const u8{ "boink_await_0 = |boink_step, boink_props| boink_start(", "boink_await_0(boink_step, boink_props),\n", "boink_part_0 = |boink_step, boink_props, boink_v0|\n" }) |n| if (std.mem.indexOf(u8, dout.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, dout.roc });
        return error.TestUnexpectedResult;
    };
    for ([_][]const u8{ "boink_template", "boink_start :" }) |n| if (std.mem.indexOf(u8, dout.roc, n) != null) {
        std.debug.print("unexpected {s} in:\n{s}\n", .{ n, dout.roc });
        return error.TestUnexpectedResult;
    };
}

test "component read labels (AW14b)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\" component>\nimport core.Io\nBinds : { q : Str, n : U64 }\n\nProps : { label : Str }\n\nlook! : Str, Io({}) => Try(Str, [Canceled])\nlook! = |q, _io| Ok(q)\n</script>\n";
    // A state hole, a prop hole, both in one element, a prop hole in a branch, a part value.
    const body = "<column><label>{n}</label><label>{label}</label><label>{label} {n}</label>{#if n > 0}<label>{label}</label>{/if}{#await |io| look!(q, io)}<label>wait</label>{:then got}<label>{got}</label>{/await}</column>";
    const src = head ++ body;
    var d: Diag = .{ .gpa = a, .file = "C.boink", .src = src };
    const out = try compile(a, src, .{ .file = "C.boink", .module = "C", .schema = &schemam.dvui, .explain = .text }, &d);
    for ([_][]const u8{
        // A state hole: a relative scope, which the engine joins to the use's write base.
        "boink_scope(\"n\", View.node(\"label\", [], [TextOf(boink_t(boink_step, boink_props, 0))])),",
        // A prop hole: no scope (it reads the use's scope).
        "\t\t\tView.node(\"label\", [], [TextOf(boink_t(boink_step, boink_props, 1))]),",
        // The prop and the state in one element: the state text has its own scope (SC1a),
        // the element none (the nesting rule).
        "View.node(\"label\", [], [TextOf(boink_t(boink_step, boink_props, 1)), View.text(\" \"), boink_scope(\"n\", TextOf(boink_t(boink_step, boink_props, 0)))]),",
        // The `{#if}` (a show) reads `n`, its child a prop: no scope around it (the rule).
        "\t\t\tShow(boink_t(boink_step, boink_props, 2), View.node(\"label\", [], [TextOf(boink_t(boink_step, boink_props, 1))])),",
        // The await key reads `q`; its part's `{got}` reads only a part value: `/@part`.
        "\"q\",\n\t\t\t\tAwait(",
        "boink_scope(\"/@part\", TextOf(|boink_m, boink_env, boink_d| boink_texts_p0(",
        // The label scope's definition in a component.
        "boink_scope = |boink_l, boink_v| Keyed(\"\\u(1)${boink_l}\", boink_v)",
    }) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    // No absolute label and no `/` (all) scope in a component.
    for ([_][]const u8{ "boink_scope(\"/n\"", "boink_scope(\"/\"", "\"/\",\n" }) |n| if (std.mem.indexOf(u8, out.roc, n) != null) {
        std.debug.print("unexpected {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    if (std.mem.indexOf(u8, out.explain, "hole  text  reads n\n") == null or std.mem.indexOf(u8, out.explain, "a component: its holes read the paths of its bindable props") == null) {
        std.debug.print("explain:\n{s}\n", .{out.explain});
        return error.TestUnexpectedResult;
    }
    // On the op list (html): a label table of the relative paths, and masks.
    const hsrc = head ++ "<div><b>{n}</b><i>{label}</i>{#if n > 0}<u>{n}</u>{:else}<s>x</s>{/if}</div>";
    var dh: Diag = .{ .gpa = a, .file = "C.boink", .src = hsrc };
    const h = try compile(a, hsrc, .{ .file = "C.boink", .module = "C", .schema = &schemam.html }, &dh);
    for ([_][]const u8{
        "boink_labels = \"n\"",
        "boink_spec_0 = [\n\t{ c: 7, n: 2, a: boink_labels, b: \"\", i: 0, j: 0 },",
        // The branch template has the table too.
        "boink_spec_1 = [\n\t{ c: 7, n: 2, a: boink_labels, b: \"\", i: 0, j: 0 },",
        "{ c: 3, n: 0, a: \"\", b: \"1\", i: 0, j: 0 },",
        // The prop hole: all ("", the use's scope).
        "{ c: 3, n: 0, a: \"\", b: \"\", i: 1, j: 0 },",
    }) |n| if (std.mem.indexOf(u8, h.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, h.roc });
        return error.TestUnexpectedResult;
    };
}

test "await (AW3): parse forms, op 17 and the settle of `ops`, the part tables, the default key" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nimport core.Io\nModel : { q : Str, n : U64 }\nload! : Str, Io({}) => Try(Str, [Canceled])\nload! = |q, _io| Ok(q)\n</script>\n";
    const src = head ++ "<div>{#await |io| load!(q, io)}<p>...</p>{:then s}<p>{s} {n}</p>{:catch e}<p>{Str.inspect(e)}</p>{/await}{#await |io| load!(\"x\", io) then t key={n}}<b>{t}</b>{/await}</div>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &schemam.html, .explain = .text }, &d);
    for ([_][]const u8{
        "Str.inspect(q)", // the default key: the model name the task reads
        "boink_str(n)", // `key={n}`
        "\t\t\ts.to_str()\n", // AW10: a part's text is the method call; a name as it is
        "(Str.inspect(e)).to_str()", // another expression in parentheses
        "boink_task_0 = |boink_m, _boink_env, _boink_d| {",
        "boink_task_1 = |_boink_m, _boink_env, _boink_d| |io| load!(\"x\", io)",
        // The start binds the task at the start, from the call (AW9.2).
        "boink_start = |boink_job, boink_then, boink_catch| |boink_m, boink_env, boink_d, _boink_k, boink_ctx, boink_settle!| {\n\tboink_task! = boink_job(boink_m, boink_env, boink_d)\n\tboink_ctx.run!(\n\t\t|boink_io|\n\t\t\tmatch boink_task!(Io.effects(boink_io)) {",
        "boink_await_0 = boink_start(boink_task_0, boink_part_0, boink_part_1)",
        "boink_await_1 = boink_start(boink_task_1, boink_part_2, |_| View.text(\"\"))",
        "boink_texts_p0 = |boink_i, boink_v0, boink_m, _boink_env, _boink_d|",
        "s = boink_v0",
        "{ c: 17, n: 0, a: \"\", b: \"1\", i: 0, j: 0 }",
        "act: boink_aw(boink_o.j, boink_cx, boink_settle!)",
        "boink_template = |boink_cx, boink_settle!|",
        "ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)",
        "import core.Io",
    }) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(std.mem.indexOf(u8, out.explain, "hole  {#await} key (the model names the task reads)  reads q") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.explain, "hole  {#await} key=  reads n") != null);
    // A hole of a part has its own read set (AW5): `{s}` reads nothing, `{n}` reads n.
    try std.testing.expect(std.mem.indexOf(u8, out.explain, "hole  text  reads nothing") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.explain, "in an `{:then}`") == null);
    // A template with no await: no op 17, the settle unused.
    const plain = head ++ "<p>{q}</p>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = plain };
    const out2 = try compile(a, plain, .{ .file = "M.boink", .module = "M", .schema = &schemam.html }, &d2);
    try std.testing.expect(std.mem.indexOf(u8, out2.roc, "boink_template = |boink_cx, _boink_settle!|") != null);
    // No start helper; `import core.Io` once (the script's own).
    try std.testing.expect(std.mem.indexOf(u8, out2.roc, "boink_aw") == null);
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, out2.roc, "import core.Io"));
}

test "await on dvui (AW6.1a, AW9.3): `Await` in the view in its key scope, part views with labels, no op list; an item task compiles" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nimport core.Io\nModel : { q : Str, count : U64, retry : U64, rows : List(Str) }\nload! : Str, Io({}) => Try(Str, [Canceled])\nload! = |q, _io| Ok(q)\n</script>\n";
    const src = head ++ "<window>{#await |io| load!(q, io)}<column><label>Loading {q}</label><button onclick={|_, ctx| ctx.log!(q)}>log</button></column>{:then s}<column><label>{s} n={count}</label><button onclick={|_| retry = retry + 1}>retry</button></column>{:catch e}<label>{Str.inspect(e)}</label>{/await}{#await |io| load!(\"x\", io) then t}<label>{t}</label>{/await}</window>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui, .explain = .text }, &d);
    for ([_][]const u8{
        // The root await in the scope of its key's read set (q): a write of another field
        // does not call the key hole.
        "boink_scope(\n\t\t\t\t\"/q\",\n\t\t\t\tAwait(\n\t\t\t\t\tboink_t(0),",
        // The pending part: a `Ctx` handler's element at the root scope (its replies write all).
        "boink_scope(\"/\", View.node(\"button\", [boink_on_with(\"click\", 0, 0)]",
        // A key that reads nothing (the short form): the scope `/@part`, so no write calls it.
        "boink_scope(\n\t\t\t\t\"/@part\",\n\t\t\t\tAwait(\n\t\t\t\t\tboink_t(5),",
        "boink_await_0 = boink_start(boink_task_0, boink_part_0, boink_part_1)",
        // The part views with the labels of a settled part (AW5), as `View.node`.
        "boink_part_0 = |boink_v0|\n\tboink_scope(\n\t\t\"/@part\",\n\t\tView.node(",
        "View.text(\" n=\"), boink_scope(\"/count\", TextOf(|boink_m, boink_env, boink_d| boink_texts_p0(",
        "On(\"click /retry\", 0, Pure(",
        "boink_part_1 = |boink_v1|\n\tboink_scope(\n\t\t\"/@part\",",
        "import core.Io",
        "import core.Ctx",
    }) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    // The view lowering: no op list, no spec list, no `Template` (D7).
    for ([_][]const u8{ "boink_template", "boink_spec", "boink_aw =", "import core.Template", "c: 17" }) |n| if (std.mem.indexOf(u8, out.roc, n) != null) {
        std.debug.print("unexpected {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    for ([_][]const u8{
        "hole  {#await} key (the model names the task reads)  reads q",
        "scope  {#await} key  reads nothing (its scope `/@part`",
        "scope  {:then} part  reads nothing (its root scope `/@part`",
        "hole  text  reads count",
        "handler  click, no list  writes retry",
    }) |n| if (std.mem.indexOf(u8, out.explain, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.explain });
        return error.TestUnexpectedResult;
    };
    // A task that reads a whole `{#each}` item compiles on dvui (AW9.3): the start binds the
    // item from the call.
    const item = head ++ "<window><column>{#each rows as row (row)}<column>{#await |io| load!(row, io) then t}<label>{t}</label>{/await}</column>{/each}</column></window>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = item };
    const out2 = try compile(a, item, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d2);
    for ([_][]const u8{"boink_await_0 = boink_start(boink_task_0, boink_part_0, |_| View.text(\"\"))"}) |n| if (std.mem.indexOf(u8, out2.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out2.roc });
        return error.TestUnexpectedResult;
    };
}

test "await target (AW6.5a, macOS M10, A6): `{#await}` on a schema with no `awaits` is AWAIT TARGET; macos, html, android and ios compile it" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nimport core.Io\nModel : { q : Str }\nload! : Str, Io({}) => Try(Str, [Canceled])\nload! = |q, _io| Ok(q)\n</script>\n";
    const mac = head ++ "<vstack>{#await |io| load!(q, io)}<text>...</text>{:then s}<text>{s}</text>{/await}</vstack>";
    // A frontend with no settle (macOS before step M10): AWAIT TARGET at the await.
    const none: schemam.Schema = comptime schemam.resolve(.{ .name = "nosettle", .include = &.{"core"}, .awaits = false });
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = mac };
    try std.testing.expectError(error.Reported, compile(a, mac, .{ .file = "M.boink", .module = "M", .schema = &none }, &d));
    try std.testing.expectEqualStrings("AWAIT TARGET", d.items.items[0].title);
    try std.testing.expect(std.mem.indexOf(u8, d.items.items[0].body, "nosettle schema") != null);
    // The macOS schema (awaits true since M10) compiles the await.
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = mac };
    _ = try compile(a, mac, .{ .file = "M.boink", .module = "M", .schema = &schemam.macos }, &d2);
    // The html schema (awaits true) compiles the await.
    const web = head ++ "<div>{#await |io| load!(q, io)}<p>...</p>{:then s}<p>{s}</p>{/await}</div>";
    var d3: Diag = .{ .gpa = a, .file = "M.boink", .src = web };
    _ = try compile(a, web, .{ .file = "M.boink", .module = "M", .schema = &schemam.html }, &d3);
    // A6: the android and ios schemas compile the await.
    const mob = head ++ "<column>{#await |io| load!(q, io)}<text>...</text>{:then s}<text>{s}</text>{/await}</column>";
    for ([_]*const schemam.Schema{ &schemam.android, &schemam.ios }) |sc| {
        var d4: Diag = .{ .gpa = a, .file = "M.boink", .src = mob };
        _ = try compile(a, mob, .{ .file = "M.boink", .module = "M", .schema = sc }, &d4);
    }
}

test "await (AW5): labels in a part view: the `/@part` root, absolute scopes, a scope per text hole, handler labels" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nimport core.Io\nModel : { q : Str, count : U64, retry : U64, cls : Str }\nload! : Str, Io({}) => Try(Str, [Canceled])\nload! = |q, _io| Ok(q)\n</script>\n";
    const src = head ++ "<div>{#await |io| load!(q, io)}<p>...</p>{:then hits}<div><p class={cls}>{hits} n={count}</p><button onclick={|_| retry = retry + 1}>Retry</button><button onclick={|_| model}>All</button><button onclick={|_, ctx| ctx.log!(hits)}>Log</button></div>{:catch e}<p>{Str.inspect(e)}</p>{/await}<p>{count}</p></div>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .schema = &schemam.html, .explain = .text }, &d);
    for ([_][]const u8{
        // The part root: `/@part`.
        "boink_part_0 = |boink_v0|\n\tboink_scope(\n\t\t\"/@part\",",
        // The element has the set of its attribute hole; each direct text hole its own:
        // `{hits}` reads nothing (the `/@part` scope), `{count}` reads count.
        "boink_scope(\"/cls\", View.el(\"p\", [Hole(",
        "[boink_scope(\"/@part\", TextOf(|boink_m, boink_env, boink_d| boink_texts_p0(",
        "View.text(\" n=\"), boink_scope(\"/count\", TextOf(",
        // Handler labels: absolute; one that writes all says `/`.
        "On(\"click /retry\", 0, Pure(",
        "On(\"click /\", 0, Pure(",
        // A handler with a Ctx: its element at the root scope, so its replies write all.
        "boink_scope(\"/\", View.el(\"button\", [On(\"click\", 0, With(",
        // The catch part: its root scope, and a hole that reads nothing has no scope of its own.
        "boink_part_1 = |boink_v1|\n\tboink_scope(\n\t\t\"/@part\",\n\t\tView.el(\"p\", [], [TextOf(",
        "boink_scope = |boink_l, boink_v| Keyed(\"\\u(1)${boink_l}\", boink_v)",
    }) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    // The root view and the op list have no label scope (`boink_view` and `boink_spec_0`).
    const view_at = std.mem.indexOf(u8, out.roc, "boink_view =").?;
    try std.testing.expect(std.mem.indexOf(u8, out.roc[view_at..], "boink_scope(") == null);
    try std.testing.expect(std.mem.indexOf(u8, out.roc, "@part\", n:") == null);
    // `boink explain`: the part rows have their sets; the part root row.
    for ([_][]const u8{
        "scope  {:then} part  reads nothing (its root scope `/@part`",
        "hole  text  reads count",
        "handler  click, no list  writes retry",
        "hole  class  reads cls",
    }) |n| if (std.mem.indexOf(u8, out.explain, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.explain });
        return error.TestUnexpectedResult;
    };
    // A template with no await: no label scope.
    const plain = head ++ "<p class={cls}>{q} n={count}</p>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = plain };
    const out2 = try compile(a, plain, .{ .file = "M.boink", .module = "M", .schema = &schemam.html }, &d2);
    try std.testing.expect(std.mem.indexOf(u8, out2.roc, "boink_scope") == null);
}

test "await each (AW6.4): an `{#each}` over a part value reads it by env index, its sets are 0; writes, `bind:`, `select=`, a `Ctx` parameter are AWAIT EACH" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nimport core.Ctx\nimport core.Io\nHit : { id : U64, name : Str }\nModel : { q : Str, picked : U64, count : U64 }\nload! : Str, Io({}) => Try(List(Hit), [Canceled])\nload! = |q, _io| Ok([{ id: 1, name: q }])\n</script>\n";
    // html: the op list and the part view.
    const html = head ++ "<main>{#await |io| load!(q, io) then hits}<ul>{#each hits as h (h.id)}<li>{h.name}<button onclick={|_| picked = h.id}>p</button></li>{/each}</ul>{/await}</main>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = html };
    const out = try compile(a, html, .{ .file = "M.boink", .module = "M", .explain = .text }, &d);
    for ([_][]const u8{
        // The item accessor reads the part value (a parameter of the part's tables).
        "boink_item_0 = |boink_v0, boink_env, boink_d| List.get(boink_v0, boink_env.get(boink_d) ?? 0) ?? crash",
        // AW10: a part's texts are method calls, not `boink_str` (`partStr`).
        "0 => boink_range(boink_v0, boink_env, boink_d).map(|h| h.id.to_str())",
        "h = boink_item_0(boink_v0, boink_env, boink_d)\n\t\t\th.name.to_str()",
        "$boink_m = { ..$boink_m, picked: boink_item_0(boink_v0, boink_env, boink_d).id }",
        // The keys read nothing; the item's hole reads nothing: the part scope `/@part` (the
        // each is in `/picked`, the outer field its handler writes).
        "EachBy(1, |boink_m, boink_env, boink_d| boink_keys_p0(0, boink_v0, boink_m, boink_env, boink_d), ",
        "View.el(\"li\", [], [boink_scope(\"/@part\", TextOf(|boink_m, boink_env, boink_d| boink_texts_p0(",
        "On(\"click /picked\", 0, Pure(",
    }) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    for ([_][]const u8{ "keys  {#each hits as h (h.id)}  reads nothing", "hole  text  reads nothing" }) |n| if (std.mem.indexOf(u8, out.explain, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.explain });
        return error.TestUnexpectedResult;
    };
    // dvui: the view lowering, the same accessor and keys.
    const dv = head ++ "<window>{#await |io| load!(q, io) then hits}<column>{#each hits as h (h.id)}<label>{h.name}</label>{/each}</column>{/await}</window>";
    var d1: Diag = .{ .gpa = a, .file = "M.boink", .src = dv };
    const out1 = try compile(a, dv, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d1);
    for ([_][]const u8{ "boink_item_0 = |boink_v0, boink_env, boink_d| List.get(boink_v0, ", "boink_range(boink_v0, boink_env, boink_d).map(|h| h.id.to_str())" }) |n| if (std.mem.indexOf(u8, out1.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out1.roc });
        return error.TestUnexpectedResult;
    };
    // The errors: a write to the item, `drop`, `bind:`, `select=`, a `Ctx` parameter, an inner each's item.
    const bad = [_][]const u8{
        "<li><button onclick={|_| h.name = \"x\"}>x</button></li>",
        "<li><button onclick={|_| drop(h)}>x</button></li>",
        "<li><input bind:value={h.name} /></li>",
        "<li><button onclick={|_, ctx| ctx.log!(h.name)}>x</button></li>",
    };
    for (bad) |body| {
        const src = try std.fmt.allocPrint(a, "{s}<main>{{#await |io| load!(q, io) then hits}}<ul>{{#each hits as h (h.id)}}{s}{{/each}}</ul>{{/await}}</main>", .{ head, body });
        var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        try std.testing.expectError(error.Reported, compile(a, src, .{ .file = "M.boink", .module = "M" }, &d2));
        try std.testing.expectEqualStrings("AWAIT EACH", d2.items.items[0].title);
    }
    const sel = head ++ "<main>{#await |io| load!(q, io) then hits}<ul>{#each hits as h (h.id) select={picked}}<li>{h.name}</li>{/each}</ul>{/await}</main>";
    var d3: Diag = .{ .gpa = a, .file = "M.boink", .src = sel };
    try std.testing.expectError(error.Reported, compile(a, sel, .{ .file = "M.boink", .module = "M" }, &d3));
    try std.testing.expectEqualStrings("AWAIT EACH", d3.items.items[0].title);
}

test "await item (AW6.2, AW9.2, AW9.3): a task that reads an `{#each}` item binds it at the start, also in a part and on dvui; the key is the item path, the dvui scope its read set" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nimport core.Io\nRow : { id : U64, q : Str, n : U64 }\nModel : { rows : List(Row), lang : Str }\nload! : Str, Str, Io({}) => Try(Str, [Canceled])\nload! = |q, l, _io| Ok(\"${q}${l}\")\n</script>\n";
    const src = head ++ "<main><ul>{#each rows as row (row.id)}<li>{#await |io| load!(row.q, lang, io)}<i>{row.n}</i>{:then s}<b>{s}</b>{/await}</li>{/each}</ul></main>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .explain = .text }, &d);
    for ([_][]const u8{
        // The task takes the model and the item's env; its prelude reads the item.
        "boink_task_0 = |boink_m, boink_env, boink_d| {\n\trow = boink_item_0(boink_m, boink_env, boink_d)\n\tlang = boink_m.lang\n",
        // The key: the model name and the item path the task reads.
        "Str.inspect((row.q, lang))",
        // The view's start binds at the start, from the call (AW9.2); the op list calls it.
        "boink_await_0 = boink_start(boink_task_0, boink_part_0, |_| View.text(\"\"))",
        "0 => boink_await_0",
        // The settle captures the block, not the call with its model box (TC1).
        "boink_b = boink_c.block\n\t\t\tboink_s(Box.unbox(boink_c.model), boink_c.env, 0, boink_c.ev, boink_cx(boink_b), |boink_p| boink_settle!(boink_b, boink_p))",
    }) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    for ([_][]const u8{ "boink_start(|_|", "_boink_ctx, _boink_settle!| {}", "boink_io.read!", "boink_settle!(boink_c.block" }) |n| if (std.mem.indexOf(u8, out.roc, n) != null) {
        std.debug.print("unexpected {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    if (std.mem.indexOf(u8, out.explain, "{#await} key (the model names and item paths the task reads)  reads lang rows.q\n") == null) {
        std.debug.print("explain:\n{s}\n", .{out.explain});
        return error.TestUnexpectedResult;
    }
    // In a part (AW9.2): an each over a model list, its item task reads the item and the part
    // value. The part's start passes the call's model and env to the task; the key is in the
    // part's table and has the item path.
    const part = head ++ "<main>{#await |io| load!(lang, lang, io) then s}<ul>{#each rows as row (row.id)}<li>{#await |io| load!(row.q, s, io) then t}<b>{t}</b>{/await}</li>{/each}</ul>{/await}</main>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = part };
    const out2 = try compile(a, part, .{ .file = "M.boink", .module = "M", .explain = .text }, &d2);
    for ([_][]const u8{
        "boink_task_1 = |boink_v0, boink_m, boink_env, boink_d| {\n\trow = boink_item_0(boink_m, boink_env, boink_d)\n\ts = boink_v0\n",
        "boink_start(|boink_m, boink_env, boink_d| boink_task_1(boink_v0, boink_m, boink_env, boink_d), |boink_r| boink_part_1(boink_v0, boink_r), |_| View.text(\"\"))",
        "row = boink_item_0(boink_m, boink_env, boink_d)\n\t\t\tStr.inspect(row.q)",
    }) |n| if (std.mem.indexOf(u8, out2.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out2.roc });
        return error.TestUnexpectedResult;
    };
    if (std.mem.indexOf(u8, out2.explain, "{#await} key (the model names and item paths the task reads)  reads rows.q\n") == null) {
        std.debug.print("explain:\n{s}\n", .{out2.explain});
        return error.TestUnexpectedResult;
    }
    // On dvui (the view lowering, AW9.3): the start binds the row from the call, and the
    // await is in a scope of its key's read set, the item path the task reads (`/rows.q`), so
    // a write of another field of the item (`rows[].n`) does not call its key hole. The item's
    // hole and the key read their bound paths alone (AW13: `/rows.n`, `lang rows.q`).
    const dv = head ++ "<window><column>{#each rows as row (row.id)}<column><label>{row.n}</label>{#await |io| load!(row.q, lang, io) then t}<label>{t}</label>{/await}</column>{/each}</column></window>";
    var d3: Diag = .{ .gpa = a, .file = "M.boink", .src = dv };
    const out3 = try compile(a, dv, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui, .explain = .text }, &d3);
    for ([_][]const u8{
        "boink_task_0 = |boink_m, boink_env, boink_d| {\n\trow = boink_item_0(boink_m, boink_env, boink_d)\n\tlang = boink_m.lang\n",
        "boink_await_0 = boink_start(boink_task_0, boink_part_0, |_| View.text(\"\"))",
        "boink_scope(\"/rows.n\", View.node(\"label\"",
        "boink_scope(\n\t\t\t\t\t\t\t\t\t\t\t\"/lang /rows.q\",\n\t\t\t\t\t\t\t\t\t\t\tAwait(\n\t\t\t\t\t\t\t\t\t\t\t\tboink_t(2),",
    }) |n| if (std.mem.indexOf(u8, out3.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out3.roc });
        return error.TestUnexpectedResult;
    };
    if (std.mem.indexOf(u8, out3.roc, "boink_aw =") != null) return error.TestUnexpectedResult;
    if (std.mem.indexOf(u8, out3.explain, "{#await} key (the model names and item paths the task reads)  reads lang rows.q\n") == null or
        std.mem.indexOf(u8, out3.explain, "scope  {#await} key  reads lang rows.q (its scope: the paths its task reads") == null)
    {
        std.debug.print("explain:\n{s}\n", .{out3.explain});
        return error.TestUnexpectedResult;
    }
}

test "await part in an each (AW12): a part hole is in the scope of what it reads, not of the lists around its await; an index reads its index path (IX1)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nimport core.Io\nRow : { id : U64, q : Str, n : U64, tags : List(Str) }\nModel : { rows : List(Row), lang : Str }\nload! : Str, Io({}) => Try(Str, [Canceled])\nload! = |q, _io| Ok(q)\n</script>\n";
    // On html (a part view, AW5 labels): `{s}` reads only the part value, so it is in the part
    // root `/@part`; `{row.n}` in `/rows.n`; the index in `/rows#` (its index path, IX1); an each in the
    // part over `row.tags` keeps the bits of its own list (`/rows.tags`).
    const src = head ++ "<main><ul>{#each rows as row, i (row.id)}<li>{#await |io| load!(row.q, io) then s}<p><b>{s}</b><i>{row.n}</i><u>{i}</u><em>{#each row.tags as t (t)}{t}{/each}</em></p>{/await}</li>{/each}</ul></main>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
    const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .explain = .text }, &d);
    for ([_][]const u8{
        "View.el(\"b\", [], [TextOf(|boink_m, boink_env, boink_d| boink_texts_p0(",
        "View.el(\"i\", [], [boink_scope(\"/rows.n\", TextOf(",
        "View.el(\"u\", [], [boink_scope(\"/rows#\", TextOf(",
        "View.el(\"em\", [], [boink_scope(\"/rows.tags\", Each(",
    }) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    for ([_][]const u8{
        "hole  text  reads nothing",
        "hole  text  reads rows.n",
        "keys  {#each row.tags as t (t)}  reads rows.tags",
        // The key hole of the await is not in the part: it reads its item path alone (AW13).
        "{#await} key (the model names and item paths the task reads)  reads rows.q\n",
    }) |n| if (std.mem.indexOf(u8, out.explain, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.explain });
        return error.TestUnexpectedResult;
    };
    // On dvui (the view lowering): the same scopes in the part view; the item's own hole
    // outside the part reads its path alone too (`/rows.n`, AW13).
    const dv = head ++ "<window><column>{#each rows as row, i (row.id)}<column><label>{row.n}</label>{#await |io| load!(row.q, io) then s}<column><label>{s}</label><label>{row.n}</label><label>{i}</label></column>{/await}</column>{/each}</column></window>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = dv };
    const out2 = try compile(a, dv, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d2);
    for ([_][]const u8{
        "boink_scope(\"/rows.n\", View.node(\"label\"",
        "View.node(\"label\", [], [TextOf(|boink_m, boink_env, boink_d| boink_texts_p0(",
        "View.node(\"label\", [], [boink_scope(\"/rows.n\", TextOf(",
        "View.node(\"label\", [], [boink_scope(\"/rows#\", TextOf(",
    }) |n| if (std.mem.indexOf(u8, out2.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out2.roc });
        return error.TestUnexpectedResult;
    };
}

test "item holes read their paths (AW13): an item hole reads its bound paths alone, in the view lowering and on the op list; the keys keep the lists" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nTag : { x : Str }\nRow : { id : U64, n : U64, tags : List(Tag) }\nModel : { rows : List(Row) }\n</script>\n";
    // DVUI: `{row.n}` in `/rows.n`, the whole item in the keys scope `/rows` (its read set is
    // the list, so it has no scope of its own), `{i}` in `/rows#`, the inner `{t.x}` in
    // `/rows.tags.x`; the inner keys keep the lists around them (`/rows /rows.tags`).
    const dv = head ++ "<window><column>{#each rows as row, i (row.id)}<column><label>{row.n}</label><label>{Str.inspect(row)}</label><label>{i}</label>{#each row.tags as t (t.x)}<label>{t.x}</label>{/each}</column>{/each}</column></window>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = dv };
    const out = try compile(a, dv, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui, .explain = .text }, &d);
    for ([_][]const u8{
        "boink_scope(\"/rows.n\", View.node(\"label\", [], [TextOf(boink_t(0))])),\n",
        "\tView.node(\"label\", [], [TextOf(boink_t(1))]),\n",
        "boink_scope(\"/rows#\", View.node(\"label\", [], [TextOf(boink_t(2))])),\n",
        "boink_scope(\"/rows /rows.tags\", Each(boink_k(1), boink_scope(\"/rows.tags.x\", View.node(\"label\"",
    }) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    for ([_][]const u8{
        "hole  text  reads rows.n\n",
        "hole  text  reads rows\n",
        "hole  text  reads rows#\n",
        "keys  {#each row.tags as t (t.x)}  reads rows rows.tags\n",
        "hole  text  reads rows.tags.x\n",
    }) |n| if (std.mem.indexOf(u8, out.explain, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.explain });
        return error.TestUnexpectedResult;
    };
    // html (the op list): the same read sets (AW13 part B).
    const web = head ++ "<main><ul>{#each rows as row, i (row.id)}<li><b>{row.n}</b><b>{Str.inspect(row)}</b><b>{i}</b>{#each row.tags as t (t.x)}<b>{t.x}</b>{/each}</li>{/each}</ul></main>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = web };
    const out2 = try compile(a, web, .{ .file = "M.boink", .module = "M", .explain = .text }, &d2);
    for ([_][]const u8{
        "hole  text  reads rows.n\n",
        "hole  text  reads rows\n",
        "hole  text  reads rows#\n",
        "keys  {#each row.tags as t (t.x)}  reads rows rows.tags\n",
        "hole  text  reads rows.tags.x\n",
    }) |n| if (std.mem.indexOf(u8, out2.explain, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out2.explain });
        return error.TestUnexpectedResult;
    };
}

test "keys mask (KM1): the keys of an inner each over a root field read the lists around it; only a root each gets the stored mark" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nRow : { id : U64, n : U64 }\nModel : { rows : List(Row), tags : List(Str) }\n</script>\n";
    // html (the op list): the outer each over `rows` (b 2) and the each over `tags` at the root
    // (b 1) get the stored mark `=`. The inner each over `tags` in the items of `rows` is not
    // stored (`isStoredEach`: depth 0 only), and its keys read `rows tags` (b 3, `enclosingBits`).
    // The outer each watches `tags`, the list of the inner each, which is not under its item
    // (EL1): it is `EachBy(1, ...)` (op 9), its keys `2` and its watch `1` (`tags` gets the
    // first bit, as the watch comes before the keys).
    const web = head ++ "<main><ul>{#each rows as row (row.id)}<li>{#each tags as t (t)}<b>{t}</b>{/each}</li>{/each}</ul><p>{#each tags as t (t)}<i>{t}</i>{/each}</p></main>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = web };
    const out = try compile(a, web, .{ .file = "M.boink", .module = "M", .explain = .text }, &d);
    for ([_][]const u8{
        "{ c: 7, n: 1, a: \"=\", b: \"\", i: 0, j: 0 },\n\t{ c: 9, n: 1, a: \"\", b: \"2 1\", i: 0, j: 0 },\n",
        "{ c: 1, n: 1, a: \"li\", b: \"\", i: 0, j: 0 },\n\t{ c: 4, n: 0, a: \"\", b: \"3\", i: 1, j: 0 },\n",
        "{ c: 7, n: 1, a: \"=\", b: \"\", i: 0, j: 0 },\n\t{ c: 4, n: 0, a: \"\", b: \"1\", i: 2, j: 0 },\n",
    }) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    if (std.mem.count(u8, out.roc, "a: \"=\"") != 2) return error.TestUnexpectedResult;
    for ([_][]const u8{
        "keys  {#each tags as t (t)}  reads tags rows\n",
        "keys  {#each tags as t (t)}  reads tags\n",
        "hole  {#each} outer reads: tags  reads tags\n",
    }) |n| if (std.mem.indexOf(u8, out.explain, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.explain });
        return error.TestUnexpectedResult;
    };
    // DVUI (the view lowering): the inner keys scope is `/tags /rows`, with no stored mark. The
    // outer each is `EachBy(1, ...)` (EL1): its scope is its keys `/rows` and its watch `/tags`.
    const dv = head ++ "<window><column>{#each rows as row (row.id)}<column>{#each tags as t (t)}<label>{t}</label>{/each}</column>{/each}</column></window>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = dv };
    const out2 = try compile(a, dv, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d2);
    const n2 = "boink_scope(\"/rows|/tags\", boink_scope(\"=\", EachBy(1, boink_k(0), boink_t(0), View.node(\"column\", [], [boink_scope(\"/tags /rows\", Each(boink_k(1), ";
    if (std.mem.indexOf(u8, out2.roc, n2) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n2, out2.roc });
        return error.TestUnexpectedResult;
    }
}

test "own text scopes (SC1): in the view lowering, the text holes of an element that read different sets each have their own scope" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nRow : { id : U64, name : Str, n : U64 }\nModel : { rows : List(Row), x : Str }\n</script>\n";
    // DVUI: `{row.name}` and `{row.n}` read different sets, so each text hole has its own
    // scope and the button has none: a write of `rows[].n` does not call `{row.name}`.
    // `{x}` alone keeps the element's scope (no own scope when all holes read one set).
    const body = "{#each rows as row (row.id)}<button>{row.name}: {row.n}</button>{/each}";
    const dv = head ++ "<window><column>" ++ body ++ "<label>{x}</label></column></window>";
    var d: Diag = .{ .gpa = a, .file = "M.boink", .src = dv };
    const out = try compile(a, dv, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui, .explain = .text }, &d);
    for ([_][]const u8{
        "View.node(\"button\", [], [boink_scope(\"/rows.name\", TextOf(boink_t(0))), View.text(\": \"), boink_scope(\"/rows.n\", TextOf(boink_t(1)))])",
        "boink_scope(\"/x\", View.node(\"label\", [], [TextOf(boink_t(2))]))",
    }) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
        return error.TestUnexpectedResult;
    };
    if (std.mem.indexOf(u8, out.roc, "boink_scope(\"/rows.name /rows.n\"") != null or
        std.mem.indexOf(u8, out.explain, "share it") != null)
    {
        std.debug.print("shared scope in:\n{s}\n{s}\n", .{ out.roc, out.explain });
        return error.TestUnexpectedResult;
    }
    // html (the op list): each hole has its own `b` mask already; no scope is written.
    const web = head ++ "<main><ul>" ++ "{#each rows as row (row.id)}<li>{row.name}: {row.n}</li>{/each}" ++ "</ul><p>{x}</p></main>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = web };
    const out2 = try compile(a, web, .{ .file = "M.boink", .module = "M" }, &d2);
    if (std.mem.indexOf(u8, out2.roc, "boink_scope(") != null) {
        std.debug.print("scope in html:\n{s}\n", .{out2.roc});
        return error.TestUnexpectedResult;
    }
}

test "index read (IX1): a hole that reads only an item's index reads the index path, and its each gets the index mark" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nimport core.Io\nRow : { id : U64, q : Str, n : U64, tags : List(Str) }\nModel : { rows : List(Row), lang : Str }\nload! : Str, Io({}) => Try(Str, [Canceled])\nload! = |q, _io| Ok(q)\nlist! : Str, Io({}) => Try(List(Str), [Canceled])\nlist! = |q, _io| Ok([q, q])\n</script>\n";
    const Case = struct { src: []const u8, roc: []const []const u8, explain: []const []const u8 = &.{}, not: []const []const u8 = &.{} };
    const cases = [_]Case{
        // `{i}` in the item: `rows#`, not the list; the mark before the stored mark.
        .{
            .src = "<main><ul>{#each rows as row, i (row.id)}<li>{i}</li>{/each}</ul></main>",
            .roc = &.{"{ c: 7, n: 1, a: \"# /rows#\", b: \"\", i: 0, j: 0 },\n\t{ c: 7, n: 1, a: \"=\", b: \"\", i: 0, j: 0 },\n\t{ c: 4, "},
            .explain = &.{ "hole  text  reads rows#\n", "reads rows (its items read its index, rows#: the index mark refreshes them when the items shift)" },
        },
        // A hole that reads the index and a field: the index path and the field, no list.
        .{
            .src = "<main><ul>{#each rows as row, i (row.id)}<li class:even={i == row.n}>x</li>{/each}</ul></main>",
            .roc = &.{"a: \"# /rows#\""},
            .explain = &.{"reads rows# rows.n\n"},
        },
        // A field alone reads its path (AW13; no index read: no mark).
        .{
            .src = "<main><ul>{#each rows as row, i (row.id)}<li>{row.n}</li>{/each}</ul></main>",
            .roc = &.{},
            .explain = &.{"hole  text  reads rows.n\n"},
            .not = &.{"\"# "},
        },
        // An inner hole that reads the outer index: the outer mark, `^` on the inner each.
        .{
            .src = "<main><ul>{#each rows as row, i (row.id)}<li>{#each row.tags as t (t)}<b>{i}</b>{/each}</li>{/each}</ul></main>",
            .roc = &.{ "a: \"# /rows#\"", "a: \"# ^\"" },
            .explain = &.{"hole  text  reads rows#\n"},
        },
        // Both indexes in the inner item.
        .{
            .src = "<main><ul>{#each rows as row, i (row.id)}<li>{#each row.tags as t, j (t)}<b>{i}.{j}</b>{/each}</li>{/each}</ul></main>",
            .roc = &.{ "a: \"# /rows#\"", "a: \"# /rows.tags# ^\"" },
            .explain = &.{ "hole  text  reads rows#\n", "hole  text  reads rows.tags#\n" },
        },
        // An index read only in a handler: no mark (the handler reads the env when it runs).
        .{
            .src = "<main><ul>{#each rows as row, i (row.id)}<li><button onclick={|_| rows = rows.drop_at(i)}>x</button></li>{/each}</ul></main>",
            .roc = &.{},
            .not = &.{"\"# "},
        },
        // An each over a part value: its list never shifts, no mark; `{i}` reads nothing it writes.
        .{
            .src = "<main>{#await |io| list!(lang, io) then xs}<ul>{#each xs as x, i (x)}<li>{i}</li>{/each}</ul>{/await}</main>",
            .roc = &.{},
            .not = &.{"\"# "},
        },
        // `{i}` in a `{:then}` part of the item: the part's scope is `/rows#`; the mark counts it.
        .{
            .src = "<main><ul>{#each rows as row, i (row.id)}<li>{#await |io| load!(row.q, io) then s}<p>{s}<u>{i}</u></p>{/await}</li>{/each}</ul></main>",
            .roc = &.{ "a: \"# /rows#\"", "View.el(\"u\", [], [boink_scope(\"/rows#\", TextOf(" },
        },
    };
    for (cases) |cs| {
        const src = try std.mem.concat(a, u8, &.{ head, cs.src });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .explain = .text }, &d);
        for (cs.roc) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
        for (cs.explain) |n| if (std.mem.indexOf(u8, out.explain, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.explain });
            return error.TestUnexpectedResult;
        };
        for (cs.not) |n| if (std.mem.indexOf(u8, out.roc, n) != null) {
            std.debug.print("unexpected {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
    }
    // DVUI (the view lowering): the mark is a label scope inside the keys scope, around the
    // stored mark; an inner each that holds an outer index read gets `# ^`.
    const dv = head ++ "<window><column>{#each rows as row, i (row.id)}<column><label>{i}</label>{#each row.tags as t (t)}<label>{i} {t}</label>{/each}</column>{/each}</column></window>";
    var d2: Diag = .{ .gpa = a, .file = "M.boink", .src = dv };
    const out2 = try compile(a, dv, .{ .file = "M.boink", .module = "M", .schema = &schemam.dvui }, &d2);
    for ([_][]const u8{
        "\"# /rows#\",\n\t\t\t\t\t\t\tboink_scope(\n\t\t\t\t\t\t\t\t\"=\",\n\t\t\t\t\t\t\t\tEach(",
        "boink_scope(\"/rows /rows.tags\", boink_scope(\"# ^\", Each(",
        // The outer `{i}` and the inner one share a hole (one arm). The inner label's two
        // text holes read different sets, so each has its own scope (SC1).
        "View.node(\"label\", [], [boink_scope(\"/rows#\", TextOf(boink_t(0))), View.text(\" \"), boink_scope(\"/rows.tags\", TextOf(boink_t(1)))])",
    }) |n| if (std.mem.indexOf(u8, out2.roc, n) == null) {
        std.debug.print("missing {s} in:\n{s}\n", .{ n, out2.roc });
        return error.TestUnexpectedResult;
    };
}

test "snippet names (SN1): a name of the snippet and the same name of its caller are two names" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nSub : { a : Str, b : Str }\nRow : { id : Str }\nModel : { sub : Sub, rows : List(Row), other : List(Row), draft : Str }\n</script>\n";
    const Case = struct { src: []const u8, roc: []const []const u8 = &.{}, not: []const []const u8 = &.{}, fails: []const u8 = "" };
    const cases = [_]Case{
        // A multi-line string can read a name that the lexer does not see: a block, in which it is not bound.
        .{
            .src = "{#snippet s(p, q)}<p>{p}{q.b}</p>{/snippet}{#snippet t(q)}<b>{q.a}</b>{@render s(Str.concat(draft,\n\\\\# ${q.a}\n), sub)}{/snippet}<main>{@render t(sub)}</main>",
            .roc = &.{"boink_c1_p = {"},
        },
        // The same names where the constant is read: no block.
        .{ .src = "{#snippet s(p)}<p>{p}</p>{/snippet}<main>{@render s(draft.concat(\"!\"))}</main>", .roc = &.{"draft = boink_m.draft\n\t\t\tp = draft.concat"}, .not = &.{"boink_c1_"} },
        // A constant of a constant, in a handler: the function is before `e = ev`.
        .{
            .src = "{#snippet t(k)}{@const c = k.concat(\"!\")}<input oninput={|e| draft = e.concat(c)} />{/snippet}<main>{#each rows as e (e.id)}<i>{@render t(e.id.concat(\"x\"))}</i>{/each}</main>",
            .roc = &.{"boink_c_boink_r1 = |boink_mm| {"},
        },
        .{
            .src = "<main>{#if True}{@const n = rows.map(|e| e.id)}{@const c = Str.join_with(n, \",\")}<input oninput={|e| draft = e.concat(c)} />{/if}</main>",
            .roc = &.{"boink_c_boink_r1 = |boink_mm| {"},
        },
        // A parameter with the name of one list, for another: not a write of the first.
        .{ .src = "{#snippet s(rows)}<button onclick={|_| rows = rows.append({ id: \"\" })}>x</button>{/snippet}<main>{#each rows as r (r.id.concat(other.len().to_str()))}<i>x</i>{/each}{@render s(other)}</main>", .not = &.{"click, shape"} },
        // A parameter named `model` is the parameter, also in a write.
        .{ .src = "{#snippet s(model)}<button onclick={|_| model.a = model.b}>{model.b}</button>{/snippet}<main>{@render s(sub)}</main>", .roc = &.{ "model = boink_m.sub", "|sub| { ..sub, a: boink_r1.b }" } },
        .{ .src = "{#snippet s(a, a)}<p>{a}</p>{/snippet}<main>{@render s(draft, draft)}</main>", .fails = "`a` is two parameters of the snippet `s`" },
        .{ .src = "{#snippet s(boink_a)}<p>{boink_a}</p>{/snippet}<main>{@render s(draft)}</main>", .fails = "Names starting with `boink_`" },
        .{ .src = "{#snippet s(_, _)}<p>x</p>{/snippet}<main>{@render s(draft, draft)}</main>" },
    };
    for (cases) |cs| {
        const src = try std.mem.concat(a, u8, &.{ head, cs.src });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        const out = compile(a, src, .{ .file = "M.boink", .module = "M" }, &d) catch |e| {
            if (cs.fails.len > 0 and d.items.items.len > 0 and std.mem.indexOf(u8, d.items.items[0].body, cs.fails) != null) continue;
            return e;
        };
        try std.testing.expect(cs.fails.len == 0);
        for (cs.roc) |n| if (std.mem.indexOf(u8, out.roc, n) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
        for (cs.not) |n| if (std.mem.indexOf(u8, out.roc, n) != null) {
            std.debug.print("unexpected {s} in:\n{s}\n", .{ n, out.roc });
            return error.TestUnexpectedResult;
        };
    }
}

test "PF3: reporting maps: the field table on the stored mark in the order of `boink_same_<list>`, key fields and the whole item plain, the fallbacks" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head = "<script lang=\"roc\">\nRow : { id : U64, label : Str, n : U64 }\nOp : { id : U64, c : Cell }\nCell := { v : U64 }\nModel : { rows : List(Row), ops : List(Op), k : U64 }\n</script>\n";
    const C = struct { body: []const u8, sc: *const Schema = &schemam.html, want: []const []const u8, not: []const []const u8 = &.{} };
    for ([_]C{
        // Entry k of the table is bit k of the compare: the key field first, then the reads.
        .{ .body = "<main><button onclick={|_| rows = rows.map(|r| { ..r, n: r.n + k })}>m</button><ul>{#each rows as r (r.id)}<li>{r.n} {r.label}</li>{/each}</ul></main>", .want = &.{
            "a: \"= rows.id rows[].n rows[].label\"",
            "\tboink_f0 = if (boink_x.id == boink_y.id) 0.U64 else 1\n\tboink_f1 = if (boink_x.n == boink_y.n) 0.U64 else 2\n\tboink_f2 = if (boink_x.label == boink_y.label) 0.U64 else 4\n",
            "Ctx.edit_map!(boink_ctx, boink_l1, |boink_it, _| boink_f1(boink_it), boink_same_rows)",
            "a: \"click =rows\"",
        } },
        // A key of the whole item: every entry is plain (a change of any field reconciles).
        .{ .body = "<main><button onclick={|_| rows = rows.map(|r| r)}>m</button><ul>{#each rows as r (Str.inspect(r))}<li>{r.n}</li>{/each}</ul></main>", .want = &.{"a: \"= rows rows.n\""} },
        // No stored each over the list: a plain write.
        .{ .body = "<main><button onclick={|_| rows = rows.map(|r| r)}>m</button><ul>{#each rows.keep_if(|r| r.n > 0) as r (r.id)}<li>{r.n}</li>{/each}</ul></main>", .want = &.{"boink_over_rows($boink_m, |rows| rows.map(|r| r))"}, .not = &.{ "edit_map!", "boink_same_rows" } },
        // A nominal type in the item: a plain write.
        .{ .body = "<main><button onclick={|_| ops = ops.map(|o| o)}>m</button><ul>{#each ops as o (o.id)}<li>{o.id}</li>{/each}</ul></main>", .want = &.{"boink_over_ops($boink_m, |ops| ops.map(|o| o))"}, .not = &.{"edit_map!"} },
        // The DVUI view lowering: the statement reports, the stored mark has no table.
        .{ .sc = &schemam.dvui, .body = "<window><button onclick={|_| rows = rows.map(|r| r)}>m</button><column>{#each rows as r (r.id)}<label>{r.label}</label>{/each}</column></window>", .want = &.{ "boink_scope(\"=\", ", "boink_same_rows" }, .not = &.{"\"= rows"} },
    }) |c| {
        const src = try std.mem.concat(a, u8, &.{ head, c.body });
        var d: Diag = .{ .gpa = a, .file = "M.boink", .src = src };
        const out = try compile(a, src, .{ .file = "M.boink", .module = "M", .schema = c.sc }, &d);
        try expectIn(out.roc, c.want, c.not);
    }
}
