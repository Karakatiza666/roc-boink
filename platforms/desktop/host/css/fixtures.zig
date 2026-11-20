//! The CSS engine fixture suite (CSS M1): `fixtures.txt`, one case per `## name`.
//!
//!     ## name
//!     env width=500 dark          (optional; media env: width, height, dark, motion)
//!     css                         the author sheet, until the next section
//!     .a { color: red }
//!     tree                        one element per line, two spaces per depth:
//!     window                      tag.class.class#id [:hover] [:checked] [| inline decls]
//!       row.a :hover | padding: 2px
//!     expect                      `N property: value` (N: the element's line in `tree`,
//!     1 color: #ff0000ff          from 0); value as the cascade computes it: `-` no winner,
//!     check bad selector          `unset` a null value; `check TEXT`: a sheet check line
//!     nocheck                     contains TEXT; `nocheck`: the sheet has no check lines
//!
//! In `css`, a line `include FILE` inserts a checked-in sheet (CSS M2: real Tailwind
//! v4.3.5 output in `tailwind/`, see `includes`).
//!
//! Each node is cascaded with its parent's computed style, as the host does.
const std = @import("std");
const tok = @import("tokenizer.zig");
const sel = @import("selector.zig");
const values = @import("values.zig");
const properties = @import("properties.zig");
const media = @import("media.zig");
const sheet_mod = @import("sheet.zig");
const cascade = @import("cascade.zig");

const PV = properties.PV;

const Case = struct {
    name: []const u8,
    line: usize,
    env: media.Env = .{},
    css: []const u8 = "",
    tree: []const u8 = "",
    expect: []const u8 = "",
};

fn writePV(v: ?PV, out: *std.ArrayList(u8), a: std.mem.Allocator) !void {
    const x = v orelse return out.appendSlice(a, "unset");
    switch (x) {
        .kw => |k| try out.appendSlice(a, k),
        .lp => |l| if (l.has_pct and l.has_px)
            try out.print(a, "calc({d}px + {d}%)", .{ l.px, l.pct })
        else if (l.has_pct)
            try out.print(a, "{d}%", .{l.pct})
        else
            try out.print(a, "{d}px", .{l.px}),
        .num => |f| try out.print(a, "{d}", .{f}),
        .color => |c| switch (c) {
            .rgba => |r| try out.print(a, "#{x:0>2}{x:0>2}{x:0>2}{x:0>2}", .{ r[0], r[1], r[2], r[3] }),
            .token => |t| try out.print(a, "@{s}", .{t}),
            .current => try out.appendSlice(a, "currentcolor"),
            .current_a => |al| try out.print(a, "currentcolor*{d:.3}", .{al}),
        },
        .ms => |ms| try out.print(a, "{d}ms", .{ms}),
        .shadow => |sh| if (sh.first) |f| {
            try out.print(a, "{d} {d} {d} {d} ", .{ f.x, f.y, f.blur, f.spread });
            try writePV(.{ .color = f.color }, out, a);
            try out.print(a, " x{d}", .{sh.count});
        } else try out.appendSlice(a, "none"),
        .family => |f| try out.print(a, "\"{s}\"", .{f}),
        .raw => |t| try tok.write(t, out, a),
    }
}

const Tree = struct {
    tags: std.ArrayList([]const u8) = .empty,
    ids: std.ArrayList([]const u8) = .empty,
    classes: std.ArrayList([]const u8) = .empty,
    parents: std.ArrayList(i32) = .empty,
    inline_css: std.ArrayList([]const u8) = .empty,
    hovered: u64 = 0,
    checked: u64 = 0,
};

fn parseTree(a: std.mem.Allocator, src: []const u8) !Tree {
    var t = Tree{};
    var stack: [32]i32 = undefined;
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |raw| {
        if (std.mem.trim(u8, raw, " ").len == 0) continue;
        var ind: usize = 0;
        while (ind < raw.len and raw[ind] == ' ') ind += 1;
        const depth = ind / 2;
        var body = raw[ind..];
        var inl: []const u8 = "";
        if (std.mem.indexOfScalar(u8, body, '|')) |bar| {
            inl = std.mem.trim(u8, body[bar + 1 ..], " ");
            body = std.mem.trim(u8, body[0..bar], " ");
        }
        const h: u32 = @intCast(t.tags.items.len);
        var words = std.mem.tokenizeScalar(u8, body, ' ');
        const head = words.next() orelse return error.BadTree;
        while (words.next()) |w| {
            if (std.mem.eql(u8, w, ":hover")) t.hovered |= @as(u64, 1) << @intCast(h);
            if (std.mem.eql(u8, w, ":checked")) t.checked |= @as(u64, 1) << @intCast(h);
        }
        // tag.class.class#id
        var tag_end: usize = 0;
        while (tag_end < head.len and head[tag_end] != '.' and head[tag_end] != '#') tag_end += 1;
        var id: []const u8 = "";
        var cls: std.ArrayList(u8) = .empty;
        var k = tag_end;
        while (k < head.len) {
            const c = head[k];
            var e = k + 1;
            while (e < head.len and head[e] != '.' and head[e] != '#') e += 1;
            if (c == '#') id = head[k + 1 .. e] else {
                if (cls.items.len > 0) try cls.append(a, ' ');
                try cls.appendSlice(a, head[k + 1 .. e]);
            }
            k = e;
        }
        stack[depth] = @intCast(h);
        try t.tags.append(a, head[0..tag_end]);
        try t.ids.append(a, id);
        try t.classes.append(a, cls.items);
        try t.parents.append(a, if (depth == 0) -1 else stack[depth - 1]);
        try t.inline_css.append(a, inl);
    }
    return t;
}

/// Sheets a case can `include` (CSS M2): Tailwind v4.3.5's output for
/// tests/desktop/tailwind/kitchen.roc and examples/desktop/tailwind/todos.roc.
const includes = [_]struct { []const u8, []const u8 }{
    .{ "tailwind/kitchen.css", @embedFile("tailwind/kitchen.css") },
    .{ "tailwind/todos.css", @embedFile("tailwind/todos.css") },
};

fn parseCases(a: std.mem.Allocator, src: []const u8) ![]Case {
    var out: std.ArrayList(Case) = .empty;
    var lines = std.mem.splitScalar(u8, src, '\n');
    var section: enum { none, css, tree, expect } = .none;
    var buf: std.ArrayList(u8) = .empty;
    var line_no: usize = 0;
    const flush = struct {
        fn f(c: *Case, s: @TypeOf(section), b: *std.ArrayList(u8), al: std.mem.Allocator) !void {
            const text = try al.dupe(u8, b.items);
            switch (s) {
                .css => c.css = text,
                .tree => c.tree = text,
                .expect => c.expect = text,
                .none => {},
            }
            b.clearRetainingCapacity();
        }
    }.f;
    while (lines.next()) |l| {
        line_no += 1;
        if (std.mem.startsWith(u8, l, "## ")) {
            if (out.items.len > 0) try flush(&out.items[out.items.len - 1], section, &buf, a);
            section = .none;
            try out.append(a, .{ .name = l[3..], .line = line_no });
            continue;
        }
        if (out.items.len == 0) continue; // the header comment
        const c = &out.items[out.items.len - 1];
        const kw = std.mem.trimEnd(u8, l, " ");
        if (std.mem.startsWith(u8, kw, "env ")) {
            var it = std.mem.tokenizeScalar(u8, kw[4..], ' ');
            while (it.next()) |w| {
                if (std.mem.eql(u8, w, "dark")) c.env.dark = true else if (std.mem.eql(u8, w, "motion")) c.env.reduced_motion = true else if (std.mem.startsWith(u8, w, "width=")) c.env.width = try std.fmt.parseFloat(f64, w[6..]) else if (std.mem.startsWith(u8, w, "height=")) c.env.height = try std.fmt.parseFloat(f64, w[7..]);
            }
            continue;
        }
        if (std.mem.eql(u8, kw, "css") or std.mem.eql(u8, kw, "tree") or std.mem.eql(u8, kw, "expect")) {
            try flush(c, section, &buf, a);
            section = if (kw[0] == 'c') .css else if (kw[0] == 't') .tree else .expect;
            continue;
        }
        if (section == .css and std.mem.startsWith(u8, kw, "include ")) {
            var found = false;
            for (includes) |inc| if (std.mem.eql(u8, inc[0], kw[8..])) {
                try buf.appendSlice(a, inc[1]);
                try buf.append(a, '\n');
                found = true;
            };
            if (!found) return error.UnknownInclude;
            continue;
        }
        try buf.appendSlice(a, l);
        try buf.append(a, '\n');
    }
    if (out.items.len > 0) try flush(&out.items[out.items.len - 1], section, &buf, a);
    return out.items;
}

/// Runs one case; a mismatch is written to `msg` (empty: the case passed).
fn runCase(gpa: std.mem.Allocator, c: Case, msg: *std.ArrayList(u8)) !void {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const s = try sheet_mod.parse(gpa, "f.css", c.css);
    defer {
        s.deinit();
        gpa.destroy(s);
    }
    const ok = try a.alloc(bool, s.media.items.len);
    for (ok, 0..) |*o, k| {
        var u = media.Uses{};
        o.* = s.mediaHolds(.{ .sel = undefined, .decls = &.{}, .layer = 0, .media = @intCast(k), .order = 0, .at = 0 }, c.env, &u);
    }
    const t = try parseTree(a, c.tree);
    const fe = cascade.FixtureE{ .f = .{
        .tags = t.tags.items,
        .ids = t.ids.items,
        .classes = t.classes.items,
        .parents = t.parents.items,
        .hovered = t.hovered,
        .checked = t.checked,
    } };
    var cas = cascade.Cascade(cascade.FixtureE).init(a, &fe);
    const ins = [_]cascade.SheetIn{.{ .sheet = s, .origin = .author, .media_ok = ok, .index = 0 }};
    const comp = try a.alloc(*cascade.Computed, t.tags.items.len);
    var inl_checks: std.ArrayList(u8) = .empty;
    const ctx = values.Ctx{ .vw = c.env.width, .vh = c.env.height };
    for (comp, 0..) |*slot, h| {
        var inl: std.ArrayList(cascade.InlineDecl) = .empty;
        if (t.inline_css.items[h].len > 0) {
            const ds = try sheet_mod.parseInline(a, "style", t.inline_css.items[h], &inl_checks);
            for (ds) |*d| try inl.append(a, .{ .decl = d, .pos = 0 });
        }
        const parent: ?*const cascade.Computed = if (t.parents.items[h] < 0) null else comp[@intCast(t.parents.items[h])];
        slot.* = try cas.compute(a, @intCast(h), &ins, inl.items, parent, null, s.registered.items, ctx, null);
    }
    var lines = std.mem.splitScalar(u8, c.expect, '\n');
    while (lines.next()) |raw| {
        const l = std.mem.trim(u8, raw, " ");
        if (l.len == 0 or l[0] == '#') continue;
        if (std.mem.eql(u8, l, "nocheck")) {
            if (s.checks.items.len > 0 or inl_checks.items.len > 0) try msg.print(gpa, "  want no check lines, got:\n{s}{s}", .{ s.checks.items, inl_checks.items });
            continue;
        }
        if (std.mem.startsWith(u8, l, "check ")) {
            const want = l[6..];
            if (std.mem.indexOf(u8, s.checks.items, want) == null and std.mem.indexOf(u8, inl_checks.items, want) == null)
                try msg.print(gpa, "  want a check line with \"{s}\", got:\n{s}{s}", .{ want, s.checks.items, inl_checks.items });
            continue;
        }
        const sp = std.mem.indexOfScalar(u8, l, ' ') orelse return error.BadExpect;
        const h = try std.fmt.parseInt(usize, l[0..sp], 10);
        const rest = l[sp + 1 ..];
        const colon = std.mem.indexOfScalar(u8, rest, ':') orelse return error.BadExpect;
        const pname = rest[0..colon];
        const want = std.mem.trim(u8, rest[colon + 1 ..], " ");
        var got: std.ArrayList(u8) = .empty;
        if (std.mem.startsWith(u8, pname, "--")) {
            if (comp[h].vars.get(pname)) |v| try tok.write(v, &got, a) else try got.appendSlice(a, "-");
            const g = std.mem.trim(u8, got.items, " ");
            if (!std.mem.eql(u8, g, want)) try msg.print(gpa, "  node {d} {s}: want {s}, got {s}\n", .{ h, pname, want, g });
            continue;
        }
        const p = switch (properties.lookup(pname)) {
            .long => |p| p,
            else => return error.BadExpectProperty,
        };
        // Inherited properties: the nearest ancestor's winner, as the host reads them.
        const w = if (properties.inherited(p)) comp[h].inherited(p) else comp[h].get(p);
        if (w) |x| try writePV(x.pv, &got, a) else try got.appendSlice(a, "-");
        if (!std.mem.eql(u8, got.items, want)) try msg.print(gpa, "  node {d} {s}: want {s}, got {s}\n", .{ h, pname, want, got.items });
    }
}

test "css fixtures (fixtures.txt)" {
    const gpa = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const cases = try parseCases(arena.allocator(), @embedFile("fixtures.txt"));
    var failed: usize = 0;
    var msg: std.ArrayList(u8) = .empty;
    defer msg.deinit(gpa);
    for (cases) |c| {
        msg.clearRetainingCapacity();
        try runCase(gpa, c, &msg);
        if (msg.items.len > 0) {
            failed += 1;
            std.debug.print("FAIL fixtures.txt:{d} {s}\n{s}", .{ c.line, c.name, msg.items });
        }
    }
    // Quiet when all pass: the build's test runner fails a test that writes to stderr.
    if (failed > 0) std.debug.print("css fixtures: {d} cases, {d} failed\n", .{ cases.len, failed });
    try std.testing.expect(cases.len >= 50);
    try std.testing.expectEqual(@as(usize, 0), failed);
}
