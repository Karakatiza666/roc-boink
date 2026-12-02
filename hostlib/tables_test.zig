//! The rules of the engine that `packages/core` has too, against the tables that hold both. In
//! hostlib/, as the engine is a module of its own in the native hosts and embeds no file above it.

const std = @import("std");
const tt = std.testing;

/// The rows of a table: its lines, with the fields percent-decoded into `buf`.
const Rows = struct {
    lines: std.mem.TokenIterator(u8, .scalar),
    buf: [4][512]u8 = undefined,
    line: []const u8 = "",

    fn of(table: []const u8) Rows {
        return .{ .lines = std.mem.tokenizeScalar(u8, table, '\n') };
    }

    fn next(r: *Rows) ?[4][]const u8 {
        while (r.lines.next()) |line| {
            if (line[0] == '#') continue;
            r.line = line;
            var out: [4][]const u8 = undefined;
            var f = std.mem.splitScalar(u8, line, ' ');
            for (&out, &r.buf) |*o, *b| o.* = std.Uri.percentDecodeBackwards(b, f.next() orelse "");
            return out;
        }
        return null;
    }
};

test "style.keeps: the table" {
    const style = @import("engine/style.zig");
    var rows = Rows.of(@embedFile("test/styles.txt"));
    var n: usize = 0;
    while (rows.next()) |r| {
        const want = std.mem.eql(u8, r[0], "keep");
        tt.expectEqual(want, style.keeps(r[1], r[2])) catch |e| {
            std.debug.print("line: {s}\n", .{rows.line});
            return e;
        };
        n += 1;
    }
    try tt.expect(n > 300);
}

test "style.keeps: what a kept value opens it closes, and nothing follows it in its declaration" {
    const style = @import("engine/style.zig");
    var rows = Rows.of(@embedFile("test/styles.txt"));
    var buf: [1200]u8 = undefined;
    while (rows.next()) |r| {
        // The deepest rows (32 brackets) have no room for one more.
        if (!std.mem.eql(u8, r[0], "keep") or r[2].len == 64) continue;
        try tt.expect(!style.keeps(r[1], try std.fmt.bufPrint(&buf, "{s}; x: y", .{r[2]})));
        tt.expect(style.keeps(r[1], try std.fmt.bufPrint(&buf, "{s} ({s})", .{ r[2], r[2] }))) catch |e| {
            std.debug.print("line: {s}\n", .{rows.line});
            return e;
        };
    }
}

test "names: the table" {
    const names = @import("engine/names.zig");
    var rows = Rows.of(@embedFile("test/names.txt"));
    var n: usize = 0;
    while (rows.next()) |r| {
        const want = std.mem.eql(u8, r[0], "keep");
        const got = if (std.mem.eql(u8, r[1], "tag")) names.isTag(r[2]) else names.isName(r[2]);
        tt.expectEqual(want, got) catch |e| {
            std.debug.print("line: {s}\n", .{rows.line});
            return e;
        };
        n += 1;
    }
    try tt.expect(n > 190);
}

/// test/markup.txt: the printer of the engine (`compile.zig`, HTML output) against the static
/// render, in the place of each row.
const markup = struct {
    const compile = @import("engine/compile.zig");
    const TS = struct { s: []const u8 };
    const TOp = struct { code: u8, n: u32 = 0, a: TS = .{ .s = "" }, b: TS = .{ .s = "" }, text: u32 = 0, keys: u32 = 0, act: u32 = 0, branch: u32 = 0 };
    fn tstr(s: *const TS) []const u8 {
        return s.s;
    }
    const C = compile.Compiler(TOp, TS, u32, tstr, .{ .output = .html, .gates = false });
    const Out = struct {
        list: std.ArrayList(C.Template) = .empty,
        fn add(ctx: *anyopaque, tm: C.Template) std.mem.Allocator.Error!u32 {
            const o: *Out = @ptrCast(@alignCast(ctx));
            try o.list.append(tt.allocator, tm);
            return @intCast(o.list.items.len - 1);
        }
        fn deinit(o: *Out) void {
            for (o.list.items) |tm| inline for (.{ "html", "refs", "holes", "handlers", "acts", "slots", "subs" }) |f| tt.allocator.free(@field(tm, f));
            o.list.deinit(tt.allocator);
        }
    };
    fn el(tag: []const u8) TOp {
        return .{ .code = compile.EL, .a = .{ .s = tag }, .n = 1 };
    }
    /// The elements around the row's element, and the markup they print.
    const Place = struct { tags: []const []const u8, open: []const u8, close: []const u8 };
    fn place(name: []const u8) Place {
        const all = [_]struct { []const u8, Place }{
            .{ "html", .{ .tags = &.{"div"}, .open = "<div>", .close = "</div>" } },
            .{ "svg", .{ .tags = &.{"svg"}, .open = "<svg>", .close = "</svg>" } },
            .{ "math", .{ .tags = &.{"math"}, .open = "<math>", .close = "</math>" } },
            .{ "fo", .{ .tags = &.{ "svg", "foreignObject" }, .open = "<svg><foreignObject>", .close = "</foreignObject></svg>" } },
            .{ "mtext", .{ .tags = &.{ "math", "mtext" }, .open = "<math><mtext>", .close = "</mtext></math>" } },
        };
        for (all) |p| if (std.mem.eql(u8, p[0], name)) return p[1];
        @panic("markup.txt: no such place");
    }
    /// The namespace of the row's element in place `p`.
    fn nsIn(p: Place, tag: []const u8) compile.Ns {
        var ns: compile.Ns = .html;
        for (p.tags) |t| ns = compile.kidsNs(compile.nsOf(t, ns), t);
        return compile.nsOf(tag, ns);
    }
    /// The HTML of the row's element in its place, with the one child op `child`.
    fn print(out: *Out, p: Place, tag: []const u8, child: TOp) ![]const u8 {
        var ops: [4]TOp = undefined;
        for (p.tags, 0..) |t, k| ops[k] = el(t);
        ops[p.tags.len] = el(tag);
        ops[p.tags.len + 1] = child;
        const r = try C.compile(tt.allocator, ops[0 .. p.tags.len + 2], &.{}, out, Out.add);
        return out.list.items[r].html;
    }
};

test "markup: void and raw text, the engine prints each row as the static render does" {
    const compile = markup.compile;
    var rows = Rows.of(@embedFile("test/markup.txt"));
    var n: usize = 0;
    var buf: [2][1200]u8 = undefined;
    while (rows.next()) |r| {
        errdefer std.debug.print("line: {s}\n", .{rows.line});
        var out = markup.Out{};
        defer out.deinit();
        const p = markup.place(r[0]);
        n += 1;
        // Static text: the page of the row.
        const got = try markup.print(&out, p, r[1], .{ .code = compile.TEXT, .a = .{ .s = r[2] } });
        try tt.expectEqualStrings(try std.fmt.bufPrint(&buf[0], "{s}{s}{s}", .{ p.open, r[3], p.close }), got);
        // A text hole: an anchor, none in a void element. The hole has its raw text element,
        // and the engine writes the value of the hole as the page has it: all, or nothing
        // when it would end the element (`endsRaw`).
        const own = markup.nsIn(p, r[1]);
        const void_ = compile.isVoid(own, r[1]);
        const open = r[3][0 .. std.mem.indexOfScalar(u8, r[3], '>').? + 1];
        const close = if (void_) "" else r[3][r[3].len - (r[1].len + 3) ..];
        const hole = try markup.print(&out, p, r[1], .{ .code = compile.TEXT_OF, .text = 1 });
        try tt.expectEqualStrings(try std.fmt.bufPrint(&buf[1], "{s}{s}{s}{s}{s}", .{ p.open, open, if (void_) "" else "<!---->", close, p.close }), hole);
        const t = out.list.items[out.list.items.len - 1];
        try tt.expectEqual(@as(usize, if (void_) 0 else 1), t.holes.len);
        if (void_) continue;
        const raw = t.holes[0].raw;
        try tt.expectEqual(compile.rawOf(own, r[1]), raw);
        if (raw == .none) continue;
        const text = r[3][open.len .. r[3].len - close.len];
        try tt.expectEqualStrings(if (compile.endsRaw(raw, r[2])) "" else r[2], text);
    }
    try tt.expectEqual(@as(usize, 30), n);
}

test "markup: a part prints its raw text in the namespace of its slot" {
    const compile = markup.compile;
    var out = markup.Out{};
    defer out.deinit();
    // An `svg` with a `show` of a `style`: the part is SVG, its text escaped.
    const ops = [_]markup.TOp{ markup.el("svg"), .{ .code = compile.SHOW, .text = 1 }, markup.el("style"), .{ .code = compile.TEXT, .a = .{ .s = "a<b" } } };
    const r = try markup.C.compile(tt.allocator, &ops, &.{}, &out, markup.Out.add);
    try tt.expectEqualStrings("<style>a&lt;b</style>", out.list.items[out.list.items.len - 2].html);
    // A switch's branch compiles at run time: the slot keeps its namespace for it (`NS_SEED`).
    const sw = [_]markup.TOp{ markup.el("math"), .{ .code = compile.SWITCH, .text = 1, .branch = 2 } };
    const s = try markup.C.compile(tt.allocator, &sw, &.{}, &out, markup.Out.add);
    try tt.expectEqual(compile.Ns.math, out.list.items[s].slots[0].ns);
    markup.C.NS_SEED = out.list.items[s].slots[0].ns;
    const b = try markup.C.compile(tt.allocator, ops[2..], &.{}, &out, markup.Out.add);
    try tt.expectEqualStrings("<style>a&lt;b</style>", out.list.items[b].html);
    // The seed is taken: the next compile is at the root, in HTML.
    const h = try markup.C.compile(tt.allocator, ops[2..], &.{}, &out, markup.Out.add);
    try tt.expectEqualStrings("<style>a<b</style>", out.list.items[h].html);
    _ = r;
}
