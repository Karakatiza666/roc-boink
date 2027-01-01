//! Tests of the HTML (block host) output of the shared template compiler (compile.zig), moved from platforms/web/host/compile.zig.

const std = @import("std");
const Allocator = std.mem.Allocator;
const compile = @import("compile.zig");
const Compiler = compile.Compiler;
const EL = compile.EL;
const TEXT = compile.TEXT;
const TEXT_OF = compile.TEXT_OF;
const EACH = compile.EACH;
const SHOW = compile.SHOW;
const SWITCH = compile.SWITCH;
const KEYED = compile.KEYED;
const SUB = compile.SUB;
const EACH_SEL = compile.EACH_SEL;
const STATIC = compile.STATIC;
const ATTR = compile.ATTR;
const BOOL = compile.BOOL;
const STYLE = compile.STYLE;
const ON = compile.ON;
const MISPLACED = compile.MISPLACED;
const ON_UP = compile.ON_UP;
const ON_AT = compile.ON_AT;
const ON_SELECT = compile.ON_SELECT;
const ON_SHAPE = compile.ON_SHAPE;
const HOLE_ATTR = compile.HOLE_ATTR;
const HOLE_BOOL = compile.HOLE_BOOL;
const HOLE_STYLE = compile.HOLE_STYLE;
const HOLE_MEDIA = compile.HOLE_MEDIA;
const SLOT_EACH = compile.SLOT_EACH;
const SLOT_SHOW = compile.SLOT_SHOW;
const SLOT_SWITCH = compile.SLOT_SWITCH;
const SLOT_EACH_SEL = compile.SLOT_EACH_SEL;
const SLOT_EACH_DEPS = compile.SLOT_EACH_DEPS;
const SLOT_GATE = compile.SLOT_GATE;
const GATE_N = compile.GATE_N;
const MODE_UP = compile.MODE_UP;
const MODE_QUIET = compile.MODE_QUIET;
const MODE_SHAPE = compile.MODE_SHAPE;

// ---------------------------------------------------------------------------
// Tests, on the build machine. A function is a number here.
// ---------------------------------------------------------------------------

const tt = std.testing;
const TS = struct { s: []const u8 };
const TOp = struct { code: u8, n: u32 = 0, a: TS = .{ .s = "" }, b: TS = .{ .s = "" }, text: u32 = 0, keys: u32 = 0, act: u32 = 0, branch: u32 = 0 };
/// The gates of the test ops: gate k is the number 70 + k.
const TGATES = [_]u32{ 70, 71 };
fn tstr(s: *const TS) []const u8 {
    return s.s;
}
const C = Compiler(TOp, TS, u32, tstr, .{ .output = .html, .gates = true });
const CD = Compiler(TOp, TS, u32, tstr, .{ .output = .html, .gates = true, .misplaced = true });
const CN = Compiler(TOp, TS, u32, tstr, .{ .output = .html, .gates = false });

fn OutOf(comptime K: type) type {
    return struct {
        list: std.ArrayList(K.Template) = .empty,
        const O = @This();
        fn add(ctx: *anyopaque, tm: K.Template) Allocator.Error!u32 {
            const o: *O = @ptrCast(@alignCast(ctx));
            try o.list.append(tt.allocator, tm);
            return @intCast(o.list.items.len - 1);
        }
        fn deinit(o: *O) void {
            for (o.list.items) |tm| {
                inline for (.{ "html", "refs", "holes", "handlers", "acts", "slots", "subs" }) |f| tt.allocator.free(@field(tm, f));
            }
            o.list.deinit(tt.allocator);
        }
    };
}
const Out = OutOf(C);
const OutN = OutOf(CN);
const OutD = OutOf(CD);

fn el(tag: []const u8, n: u32) TOp {
    return .{ .code = EL, .a = .{ .s = tag }, .n = n };
}
fn op(code: u8, a: []const u8, b: []const u8, f: u32) TOp {
    return .{ .code = code, .a = .{ .s = a }, .b = .{ .s = b }, .text = f, .keys = f, .act = f, .branch = f };
}

fn run(out: *Out, ops: []const TOp) !u32 {
    return C.compile(tt.allocator, ops, &TGATES, out, Out.add);
}

test "the text of style and script is raw: not escaped, as the HTML parser reads it" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("div", 3), el("style", 1), op(TEXT, "a > b { content: \"<&>\" }", "", 0), el("script", 1), op(TEXT, "if (a < b && c) {}", "", 0), el("p", 1), op(TEXT, "a < b", "", 0) });
    try tt.expectEqualStrings("<div><style>a > b { content: \"<&>\" }</style><script>if (a < b && c) {}</script><p>a &lt; b</p></div>", out.list.items[r].html);
}

test "RX1: in style and script, text children with a hole among them are one anchor, a raw text group" {
    var out = Out{};
    defer out.deinit();
    const rows = [_]struct { ops: []const TOp, html: []const u8, at: []const u8 }{
        .{ .ops = &.{ el("script", 2), op(TEXT_OF, "", "", 1), op(TEXT, " /* s */ ", "", 0) }, .html = "<script><!----></script>", .at = &.{0} },
        .{ .ops = &.{ el("script", 3), op(TEXT, "a", "", 0), op(TEXT_OF, "", "", 1), op(TEXT, "b", "", 0) }, .html = "<script><!----></script>", .at = &.{1} },
        .{ .ops = &.{ el("STYLE", 3), op(TEXT_OF, "", "", 1), op(TEXT, "x", "", 0), op(TEXT_OF, "", "", 2) }, .html = "<STYLE><!----></STYLE>", .at = &.{ 0, 2 } },
        // The engine checks the whole text of a group (`endsRaw`), static text too.
        .{ .ops = &.{ el("style", 2), op(TEXT_OF, "", "", 1), op(TEXT, "</STYLE><b>", "", 0) }, .html = "<style><!----></style>", .at = &.{0} },
    };
    for (rows) |row| {
        const tm = out.list.items[try run(&out, row.ops)];
        try tt.expectEqualStrings(row.html, tm.html);
        try tt.expectEqual(row.at.len, tm.holes.len);
        for (tm.holes, row.at) |h, at| {
            try tt.expectEqual(@as(u8, @intCast(row.ops.len - 1)), h.raw_n);
            try tt.expectEqual(at, h.raw_at);
            try tt.expectEqual(tm.holes[0].ref, h.ref);
        }
    }
    // One hole alone, static text alone, and SVG `style` (escaped text) are no group.
    const one = out.list.items[try run(&out, &.{ el("style", 1), op(TEXT_OF, "", "", 1) })];
    try tt.expectEqual(@as(u8, 0), one.holes[0].raw_n);
    const svg = out.list.items[try run(&out, &.{ el("svg", 1), el("style", 2), op(TEXT, "a", "", 0), op(TEXT_OF, "", "", 1) })];
    try tt.expectEqualStrings("<svg><style>a<!----></style></svg>", svg.html);
    try tt.expectEqual(@as(u8, 0), svg.holes[0].raw_n);
    // Any other child of a raw text element is refused (the host traps on the template, so
    // what the compile made is not freed: an arena).
    var arena = std.heap.ArenaAllocator.init(tt.allocator);
    defer arena.deinit();
    try tt.expectError(error.OutOfMemory, C.compile(arena.allocator(), &.{ el("script", 2), op(SWITCH, "", "", 3), op(TEXT, " /* s */ ", "", 0) }, &TGATES, &out, Out.add));
    try tt.expectError(error.OutOfMemory, C.compile(arena.allocator(), &.{ el("style", 1), el("b", 0) }, &TGATES, &out, Out.add));
}

test "static attributes go in the HTML; a text hole is a comment with a ref" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("p", 2), op(STATIC, "class", "a\"", 0), op(TEXT, "x < y & \"z\"", "", 0), op(TEXT_OF, "", "", 7) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<p class=\"a&quot;\">x &lt; y &amp; \"z\"<!----></p>", tm.html);
    try tt.expectEqualSlices(u32, &.{ 2, 0, 1, 1, 0 }, tm.refs);
    try tt.expectEqual(@as(usize, 1), tm.holes.len);
    try tt.expectEqual(@as(u32, 0), tm.holes[0].ref);
    try tt.expectEqual(@as(u32, 7), tm.holes[0].f);
    try tt.expectEqual(@as(u32, 1), tm.first);
    try tt.expectEqual(@as(u32, 1), tm.last);
    try tt.expectEqual(@as(u32, 0), tm.lead);
}

var t_misplaced: [64]u8 = undefined;
var t_misplaced_len: usize = 0;
var t_misplaced_calls: usize = 0;
fn tMisplaced(event: []const u8, what: []const u8) void {
    const s = std.fmt.bufPrint(&t_misplaced, "{s} {s}", .{ what, event }) catch unreachable;
    t_misplaced_len = s.len;
    t_misplaced_calls += 1;
}

test "an item action outside its list is no attribute; a compile with `misplaced` tells the host hook once (MP1)" {
    const ops = [_]TOp{ el("button", 0), op(MISPLACED, "click", "remove_if", 0), op(ON, "click", "", 2) };
    t_misplaced_calls = 0;
    compile.misplaced = &tMisplaced;
    defer compile.misplaced = null;
    var out = OutD{};
    defer out.deinit();
    const r = try CD.compile(tt.allocator, &ops, &TGATES, &out, OutD.add);
    try tt.expectEqualStrings("<button></button>", out.list.items[r].html);
    try tt.expectEqualStrings("remove_if click", t_misplaced[0..t_misplaced_len]);
    try tt.expectEqual(@as(usize, 1), t_misplaced_calls);
    try tt.expectEqual(@as(usize, 1), out.list.items[r].handlers.len);
    // Not asked for (the web): no call.
    t_misplaced_calls = 0;
    var plain = Out{};
    defer plain.deinit();
    _ = try run(&plain, &ops);
    try tt.expectEqual(@as(usize, 0), t_misplaced_calls);
}

test "media hole (web-apis 3.4): op 15 on the web is a hole of kind HOLE_MEDIA with no markup; with `misplaced` it is MISPLACED" {
    const ops = [_]TOp{ el("video", 0), op(STATIC, "src", "/a.webm", 0), op(MISPLACED, "paused", "", 1), op(ATTR, "title", "", 2), op(MISPLACED, "time", "", 3) };
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &ops);
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<video src=\"/a.webm\"></video>", tm.html);
    try tt.expectEqual(@as(usize, 3), tm.holes.len);
    try tt.expectEqual(HOLE_MEDIA, tm.holes[0].kind);
    try tt.expectEqualStrings("paused", tm.holes[0].name.s);
    try tt.expectEqual(HOLE_ATTR, tm.holes[1].kind);
    try tt.expectEqual(HOLE_MEDIA, tm.holes[2].kind);
    try tt.expectEqual(@as(u32, 3), tm.holes[2].f);
    // A host that reports item actions outside their list reads op 15 as one of them: no hole.
    t_misplaced_calls = 0;
    compile.misplaced = &tMisplaced;
    defer compile.misplaced = null;
    var reported = OutD{};
    defer reported.deinit();
    const d = try CD.compile(tt.allocator, &ops, &TGATES, &reported, OutD.add);
    try tt.expectEqual(@as(usize, 1), reported.list.items[d].holes.len);
    try tt.expectEqual(@as(usize, 2), t_misplaced_calls);
}

test "adjacent static texts are one DOM node, so the hole after them is node 1" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("div", 5), op(TEXT, "a", "", 0), op(TEXT, "", "", 0), op(TEXT, "b", "", 0), op(TEXT_OF, "", "", 1), el("br", 0) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<div>ab<!----><br></div>", tm.html);
    try tt.expectEqualSlices(u32, &.{ 2, 0, 1, 1, 0 }, tm.refs);
}

test "a template without nodes gets one comment" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{op(TEXT, "", "", 0)});
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<!---->", tm.html);
    try tt.expectEqualSlices(u32, &.{ 1, 0 }, tm.refs);
    try tt.expectEqual(@as(u32, 0), tm.first);
}

test "each: a slot at an anchor, with the item as a child template" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("ul", 1), op(EACH, "", "", 3), el("li", 1), op(TEXT_OF, "", "", 4) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<ul><!----></ul>", tm.html);
    try tt.expectEqual(@as(usize, 2), out.list.items.len);
    try tt.expectEqual(@as(u32, 0), tm.slots[0].child);
    try tt.expectEqual(@as(u32, 3), tm.slots[0].keys);
    try tt.expectEqualStrings("<li><!----></li>", out.list.items[0].html);
    try tt.expectEqual(@as(usize, 1), out.list.items[0].holes.len);
}

test "a slot first at the top level is the lead; show and switch; op KEYED with n 0 and no mark is a plain scope (C1)" {
    var out = Out{};
    defer out.deinit();
    const top = try run(&out, &.{ op(SHOW, "", "", 1), el("b", 0) });
    try tt.expectEqual(@as(u32, 1), out.list.items[top].lead);
    const r = try run(&out, &.{ el("div", 3), op(SHOW, "", "", 1), el("b", 0), op(KEYED, "k", "", 0), op(TEXT_OF, "", "", 2), op(SWITCH, "", "", 3) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(u32, 0), tm.lead);
    try tt.expectEqual(@as(usize, 2), tm.slots.len);
    try tt.expectEqual(SLOT_SHOW, tm.slots[0].kind);
    try tt.expectEqual(SLOT_SWITCH, tm.slots[1].kind);
    try tt.expectEqual(@as(u32, 3), tm.slots[1].branch);
    // The hole under op KEYED is the template's own.
    try tt.expectEqual(@as(usize, 1), tm.holes.len);
    try tt.expectEqual(@as(u32, 2), tm.holes[0].f);
    try tt.expectEqualStrings("<div><!----><!----><!----></div>", tm.html);
}

test "style holes go last; handlers of one event are one handler" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("input", 0), op(STYLE, "color", "", 1), op(ATTR, "value", "", 2), op(ON, "keydown", "", 3), op(ON_UP, "input", "", 4), op(ON, "keydown", "", 5), op(BOOL, "checked", "", 6) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<input>", tm.html);
    try tt.expectEqual(@as(usize, 3), tm.holes.len);
    try tt.expectEqual(HOLE_ATTR, tm.holes[0].kind);
    try tt.expectEqual(HOLE_BOOL, tm.holes[1].kind);
    try tt.expectEqual(HOLE_STYLE, tm.holes[2].kind);
    try tt.expectEqual(@as(usize, 2), tm.handlers.len);
    try tt.expectEqualStrings("keydown", tm.handlers[0].event.s);
    try tt.expectEqualSlices(u32, &.{ 3, 5 }, tm.acts[tm.handlers[0].off..][0..tm.handlers[0].len]);
    try tt.expectEqual(@as(u8, 0), tm.handlers[0].mode);
    try tt.expectEqual(MODE_UP, tm.handlers[1].mode);
}

test "handler modes: select only when all handlers of the event are selects with one origin; bit 2 alone is cleared (C4c)" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("input", 0), op(ON_AT, "input", "", 1), op(ON_SELECT, "click", "", 2), op(ON_AT, "keydown", "", 3), op(ON, "keydown", "", 4), op(ON_AT, "blur", "", 5), op(ON_SELECT, "blur", "", 6), op(ON_UP, "change", "", 7), op(ON_SELECT, "change", "", 8) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 5), tm.handlers.len);
    try tt.expectEqual(@as(u8, 0), tm.handlers[0].mode);
    try tt.expectEqual(MODE_UP | MODE_QUIET, tm.handlers[1].mode);
    try tt.expectEqual(@as(u8, 0), tm.handlers[2].mode);
    try tt.expectEqual(MODE_UP, tm.handlers[3].mode);
    try tt.expectEqual(MODE_UP, tm.handlers[4].mode);
}

test "handler modes: shape only when all handlers of the event are shape" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("input", 0), op(ON_SHAPE, "click", "", 1), op(ON_SHAPE, "keydown", "", 2), op(ON_SHAPE, "keydown", "", 3), op(ON_SHAPE, "blur", "", 4), op(ON, "blur", "", 5), op(ON_SHAPE, "input", "", 6), op(ON_AT, "input", "", 7) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 4), tm.handlers.len);
    try tt.expectEqual(MODE_SHAPE, tm.handlers[0].mode);
    try tt.expectEqual(MODE_SHAPE, tm.handlers[1].mode);
    try tt.expectEqual(@as(u8, 0), tm.handlers[2].mode);
    try tt.expectEqual(@as(u8, 0), tm.handlers[3].mode);
}

test "each with a selection: a slot with the selected key hole and the item template" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("ul", 1), op(EACH_SEL, "", "", 3), el("li", 0) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<ul><!----></ul>", tm.html);
    try tt.expectEqual(SLOT_EACH_SEL, tm.slots[0].kind);
    try tt.expectEqual(@as(u32, 3), tm.slots[0].text);
    try tt.expectEqual(@as(u32, 3), tm.slots[0].keys);
    try tt.expectEqualStrings("<li></li>", out.list.items[tm.slots[0].child].html);
    // A void element skips an each with a selection as one node.
    const v = try run(&out, &.{ el("p", 2), el("br", 1), op(EACH_SEL, "", "", 3), el("i", 0), op(TEXT_OF, "", "", 4) });
    try tt.expectEqualStrings("<p><br><!----></p>", out.list.items[v].html);
}

test "each with shared state: op EACH_SEL with n 1 gives a deps slot" {
    var out = Out{};
    defer out.deinit();
    var o = op(EACH_SEL, "", "", 3);
    o.n = 1;
    const r = try run(&out, &.{ el("ul", 1), o, el("li", 0) });
    const tm = out.list.items[r];
    try tt.expectEqual(SLOT_EACH_DEPS, tm.slots[0].kind);
    try tt.expectEqual(@as(u32, 3), tm.slots[0].text);
    try tt.expectEqualStrings("<li></li>", out.list.items[tm.slots[0].child].html);
}

test "a subscription is not a DOM node; void children are skipped" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("p", 3), op(SUB, "every", "10", 9), op(TEXT_OF, "", "", 1), el("br", 1), op(TEXT, "lost", "", 0) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<p><!----><br></p>", tm.html);
    try tt.expectEqualSlices(u32, &.{ 2, 0, 0, 1, 0 }, tm.refs);
    try tt.expectEqual(@as(usize, 1), tm.subs.len);
    try tt.expectEqualStrings("10", tm.subs[0].arg.s);
}

test "a gate before an each makes it a gated each slot; before another node, a gated part" {
    var out = Out{};
    defer out.deinit();
    var gate = op(EACH_SEL, "", "", 0);
    gate.n = GATE_N;
    var gate2 = gate;
    gate2.n = GATE_N + 1;
    const r = try run(&out, &.{ el("div", 3), gate, op(EACH, "", "", 3), el("p", 0), gate2, el("p", 1), op(TEXT_OF, "", "", 4), op(EACH, "", "", 5), el("b", 0) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<div><!----><!----><!----></div>", tm.html);
    try tt.expectEqual(@as(usize, 3), tm.slots.len);
    try tt.expectEqual(SLOT_EACH, tm.slots[0].kind);
    try tt.expect(tm.slots[0].gated);
    try tt.expectEqual(@as(u32, 70), tm.slots[0].diff);
    try tt.expectEqual(@as(u32, 3), tm.slots[0].keys);
    try tt.expectEqual(SLOT_GATE, tm.slots[1].kind);
    try tt.expectEqual(@as(u32, 71), tm.slots[1].diff);
    try tt.expectEqual(@as(usize, 1), out.list.items[tm.slots[1].child].holes.len);
    try tt.expectEqual(SLOT_EACH, tm.slots[2].kind);
    try tt.expect(!tm.slots[2].gated);
}

test "without the gate engine a gate is transparent: its child compiles in its place" {
    var out = OutN{};
    defer out.deinit();
    var gate = op(EACH_SEL, "", "", 0);
    gate.n = GATE_N;
    var gate2 = gate;
    gate2.n = GATE_N + 1;
    const gated = [_]TOp{ el("div", 2), gate, op(EACH, "", "", 3), el("p", 0), gate2, el("p", 1), op(TEXT_OF, "", "", 4) };
    const plain = [_]TOp{ el("div", 2), op(EACH, "", "", 3), el("p", 0), el("p", 1), op(TEXT_OF, "", "", 4) };
    const r = try CN.compile(tt.allocator, &gated, &.{}, &out, OutN.add);
    var out2 = OutN{};
    defer out2.deinit();
    const r2 = try CN.compile(tt.allocator, &plain, &.{}, &out2, OutN.add);
    const tm = out.list.items[r];
    const tm2 = out2.list.items[r2];
    try tt.expectEqualStrings("<div><!----><p><!----></p></div>", tm.html);
    try tt.expectEqualStrings(tm2.html, tm.html);
    try tt.expectEqual(@as(usize, 1), tm.slots.len);
    try tt.expectEqual(SLOT_EACH, tm.slots[0].kind);
    try tt.expect(!tm.slots[0].gated);
    try tt.expectEqual(@as(u32, 3), tm.slots[0].keys);
    try tt.expectEqual(tm2.holes.len, tm.holes.len);
    try tt.expectEqual(out2.list.items.len, out.list.items.len);
}

test "read and write sets: decimal field bits in b, empty or malformed is all fields" {
    try std.testing.expectEqual(@as(u64, 5), compile.depsOf("5 12", 0));
    try std.testing.expectEqual(@as(u64, 12), compile.depsOf("5 12", 1));
    try std.testing.expectEqual(compile.ALL, compile.depsOf("5", 1));
    try std.testing.expectEqual(compile.ALL, compile.depsOf("", 0));
    try std.testing.expectEqual(compile.ALL, compile.depsOf("x1", 0));
    try std.testing.expectEqual(@as(u64, 9223372036854775808), compile.depsOf("9223372036854775808", 0));
}

const CS = Compiler(TOp, TS, u32, tstr, .{ .output = .html, .gates = false, .sets = true });
const OutS = OutOf(CS);

test "a subscription has its handler's mode in n bits 0 to 2, and with bit 3 its write set from bit 4 (E2)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    var every = op(SUB, "every", "10", 9);
    every.n = 4 | 8 | (5 << 4);
    var port = op(SUB, "port", "ping", 8);
    port.n = 1;
    // The mask names the paths of the label table around it: bits 0 and 2 are `a` and `c`.
    const r = try CS.compile(tt.allocator, &.{ table("a b c"), el("p", 3), every, port, op(TEXT_OF, "", "4", 1) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    try tt.expectEqual(@as(u8, 4), t.subs[0].mode);
    try tt.expectEqual(t.holes[0].deps, wm(t.subs[0].deps));
    try tt.expectEqual(@as(u8, 1), t.subs[1].mode);
    try tt.expectEqual(compile.ALL, wm(t.subs[1].deps));
}

/// The read bits of a write set without the bit that holes with no labels have
/// (`writeMask` sets it for every write of something); ALL stays ALL.
fn wm(w: u64) u64 {
    const m = CS.writeMask(w);
    return if (m == compile.ALL) m else m & ~(@as(u64, 1) << 63);
}

/// A label table (op KEYED, `n` LABEL_TABLE) around one child.
fn table(names: []const u8) TOp {
    return .{ .code = KEYED, .n = compile.LABEL_TABLE, .a = .{ .s = names } };
}

test "a mask names the paths of its label table; a handler wakes the holes that read what it writes; no table is all (W1)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const body = [_]TOp{ el("p", 2), op(ON, "click", "2", 5), op(TEXT_OF, "", "1", 1), op(TEXT_OF, "", "2", 2) };
    const r = try CS.compile(tt.allocator, &([_]TOp{table("todos draft")} ++ body), &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    try tt.expectEqual(@as(usize, 0), t.slots.len);
    try tt.expect(t.holes[0].deps != t.holes[1].deps);
    try tt.expectEqual(@as(u32, 1), @popCount(t.holes[0].deps));
    try tt.expectEqual(t.holes[1].deps, wm(t.handlers[0].deps));
    try tt.expectEqual(@as(u32, 2), CS.readPaths());
    const r2 = try CS.compile(tt.allocator, &body, &TGATES, &out, OutS.add);
    try tt.expectEqual(compile.ALL, out.list.items[r2].holes[0].deps);
    try tt.expectEqual(compile.ALL, wm(out.list.items[r2].handlers[0].deps));
}

test "a write wakes a read path that a template compiled after the handler brings (a switch branch, W1)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const r = try CS.compile(tt.allocator, &.{ table("x y"), el("button", 1), op(ON, "click", "1", 5), op(TEXT_OF, "", "2", 1) }, &TGATES, &out, OutS.add);
    const h = out.list.items[r].handlers[0];
    // Nothing reads `x` by name yet: only the bit of the holes with no labels.
    const unlabelled: u64 = 1 << 63;
    try tt.expectEqual(unlabelled, CS.writeMask(h.deps));
    const r2 = try CS.compile(tt.allocator, &.{ table("x"), el("i", 1), op(TEXT_OF, "", "1", 1) }, &TGATES, &out, OutS.add);
    try tt.expectEqual(out.list.items[r2].holes[0].deps | unlabelled, CS.writeMask(h.deps));
}

test "paths overlap at a dot: a write of `settings` wakes `settings.theme`, not `settingsx` (W1)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const r = try CS.compile(tt.allocator, &.{ el("p", 3), op(ON, "click", "settings", 5), op(ON, "input", "settings.theme.dark", 6), op(TEXT_OF, "", "settings.theme", 1), op(TEXT_OF, "", "settingsx", 2), op(TEXT_OF, "", "settings", 3) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    const theme = t.holes[0].deps;
    const x = t.holes[1].deps;
    const whole = t.holes[2].deps;
    try tt.expectEqual(theme | whole, wm(t.handlers[0].deps));
    try tt.expectEqual(theme | whole, wm(t.handlers[1].deps));
    try tt.expect(wm(t.handlers[0].deps) & x == 0);
}

/// A label scope as `Lift.scope` lowers it: op KEYED, `n` 0, `a` LABEL_MARK then the labels.
fn scopeOp(labels: []const u8) TOp {
    return .{ .code = KEYED, .n = 0, .a = .{ .s = labels } };
}

test "a label scope (op KEYED, n 1, or n 0 with the mark) makes no slot; names and masks under it join its labels (W2)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    var scope = op(KEYED, "settings", "", 0);
    scope.n = 1;
    // The table names `theme`; under `settings` the mask reads `settings.theme`.
    const r = try CS.compile(tt.allocator, &.{ table("theme"), el("div", 2), scope, el("p", 1), op(TEXT_OF, "", "1", 1), op(TEXT_OF, "", "settings.theme", 2) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    try tt.expectEqual(@as(usize, 0), t.slots.len);
    try tt.expectEqual(t.holes[1].deps, t.holes[0].deps);
    try tt.expect(t.holes[0].deps != compile.ALL);
    // The marked form, nested: `done` under `todos` is `todos.done` (a name is relative to
    // the scope around it); an empty token is the scope.
    const r2 = try CS.compile(tt.allocator, &.{ scopeOp("\x01todos"), el("ul", 3), op(TEXT_OF, "", "", 1), scopeOp("\x01done"), op(TEXT_OF, "", "", 2), op(TEXT_OF, "", "done", 3) }, &TGATES, &out, OutS.add);
    const t2 = out.list.items[r2];
    try tt.expectEqual(@as(usize, 0), t2.slots.len);
    try tt.expectEqual(t2.holes[2].deps, t2.holes[1].deps);
    try tt.expect(t2.holes[0].deps != t2.holes[1].deps);
    // A write of `todos` wakes both; a write of `todos.done` too (overlap at a dot).
    const r3 = try CS.compile(tt.allocator, &.{ el("b", 0), op(ON, "click todos.done", "", 5) }, &TGATES, &out, OutS.add);
    try tt.expectEqual(t2.holes[0].deps | t2.holes[1].deps, wm(out.list.items[r3].handlers[0].deps));
}

test "op KEYED with n 0 and no label mark makes no slot; the sets under it are those of the scope around it (C1)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    // `scope("todos", ... plain "k" (hole "done", hole "")) ...)`: `todos.done` and `todos`.
    const r = try CS.compile(tt.allocator, &.{ scopeOp("\x01todos"), el("ul", 1), op(KEYED, "k", "", 0), el("li", 2), op(TEXT_OF, "", "done", 1), op(TEXT_OF, "", "", 2) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    try tt.expectEqual(@as(usize, 0), t.slots.len);
    try tt.expectEqual(@as(usize, 2), t.holes.len);
    const r2 = try CS.compile(tt.allocator, &.{ el("i", 2), op(TEXT_OF, "", "todos.done", 1), op(TEXT_OF, "", "todos", 2) }, &TGATES, &out, OutS.add);
    const t2 = out.list.items[r2];
    try tt.expectEqual(t2.holes[0].deps, t.holes[0].deps);
    try tt.expectEqual(t2.holes[1].deps, t.holes[1].deps);
}

test "under a scope a label that names one of its labels is that label, not a path joined to it (W2)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    // `scope("todos filter", ... scope("todos", hole) ... hole "filter")`: `todos` and `filter`, not `todos.todos`.
    const r = try CS.compile(tt.allocator, &.{ scopeOp("\x01todos filter"), el("div", 4), scopeOp("\x01todos"), op(TEXT_OF, "", "", 1), op(TEXT_OF, "", "filter", 2), op(TEXT_OF, "", "", 3), scopeOp("\x01done"), op(TEXT_OF, "", "", 4) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    const r2 = try CS.compile(tt.allocator, &.{ el("i", 4), op(TEXT_OF, "", "todos", 1), op(TEXT_OF, "", "filter", 2), op(TEXT_OF, "", "todos.done", 3), op(TEXT_OF, "", "filter.done", 4) }, &TGATES, &out, OutS.add);
    const t2 = out.list.items[r2];
    try tt.expectEqual(t2.holes[0].deps, t.holes[0].deps);
    try tt.expectEqual(t2.holes[1].deps, t.holes[1].deps);
    try tt.expectEqual(t2.holes[0].deps | t2.holes[1].deps, t.holes[2].deps);
    try tt.expectEqual(t2.holes[2].deps | t2.holes[3].deps, t.holes[3].deps);
}

test "a label that starts with / is a path from the root, in any scope; / alone is the root (W2)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    // `scope("todos", ... scope("/filter", hole) ... hole "/draft")`, and a handler in `scope("draft")` that writes `/todos`.
    const r = try CS.compile(tt.allocator, &.{ scopeOp("\x01todos"), el("div", 4), scopeOp("\x01/filter"), op(TEXT_OF, "", "", 1), op(TEXT_OF, "", "/draft", 2), scopeOp("\x01/"), op(TEXT_OF, "", "", 3), scopeOp("\x01draft"), el("i", 0), op(ON, "click /todos", "", 5) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    const r2 = try CS.compile(tt.allocator, &.{ el("i", 3), op(TEXT_OF, "", "filter", 1), op(TEXT_OF, "", "draft", 2), op(TEXT_OF, "", "todos", 3) }, &TGATES, &out, OutS.add);
    const t2 = out.list.items[r2];
    try tt.expectEqual(t2.holes[0].deps, t.holes[0].deps);
    try tt.expectEqual(t2.holes[1].deps, t.holes[1].deps);
    try tt.expectEqual(compile.ALL, t.holes[2].deps);
    try tt.expectEqual(t2.holes[2].deps, wm(t.handlers[0].deps));
}

test "a write base (op KEYED, n 0, byte 2): a handler's relative labels join to it, not to the label scope; holes keep the scope; a relative base joins to the base around it, else to the scope (AW14 D2, named CB1)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    // The read paths: title, rows.c.n, rows.c.k, rows.c.sub.n, rows.x, a.sub.n, a.n.
    const r0 = try CS.compile(tt.allocator, &.{ el("i", 7), op(TEXT_OF, "", "title", 1), op(TEXT_OF, "", "rows.c.n", 2), op(TEXT_OF, "", "rows.c.k", 3), op(TEXT_OF, "", "rows.c.sub.n", 4), op(TEXT_OF, "", "rows.x", 5), op(TEXT_OF, "", "a.sub.n", 6), op(TEXT_OF, "", "a.n", 7) }, &TGATES, &out, OutS.add);
    const rd = out.list.items[r0].holes;
    // scope("title rows rows.c", base("c:/rows[].c", div[{""}, b(click c.n c.k), base("c:c.sub", i(click c.n)), u(click)]))
    const r = try CS.compile(tt.allocator, &.{ scopeOp("\x01title rows rows.c"), op(KEYED, "\x02c:/rows[].c", "", 0), el("div", 4), op(TEXT_OF, "", "", 1), el("b", 0), op(ON, "click c.n c.k", "", 5), op(KEYED, "\x02c:c.sub", "", 0), el("i", 0), op(ON, "click c.n", "", 6), el("u", 0), op(ON, "click", "", 7) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    // The hole reads the label scope, as without the base.
    const r1 = try CS.compile(tt.allocator, &.{ scopeOp("\x01title rows rows.c"), el("p", 1), op(TEXT_OF, "", "", 1) }, &TGATES, &out, OutS.add);
    try tt.expectEqual(out.list.items[r1].holes[0].deps, t.holes[0].deps);
    // `click c.n c.k` writes `rows[].c.n rows[].c.k` (they also wake `rows` and `rows.c`, the
    // lists they keep): not `title`, `rows.x` or another use's paths.
    const other = rd[0].deps | rd[4].deps | rd[5].deps | rd[6].deps;
    try tt.expectEqual(rd[1].deps | rd[2].deps, wm(t.handlers[0].deps) & (rd[1].deps | rd[2].deps | rd[3].deps | other));
    // Under `c:c.sub`: `rows[].c.sub.n`.
    try tt.expectEqual(rd[3].deps, wm(t.handlers[1].deps) & (rd[1].deps | rd[2].deps | rd[3].deps | other));
    // No labels: the label scope, as without a base.
    const r4 = try CS.compile(tt.allocator, &.{ scopeOp("\x01title rows rows.c"), el("u", 0), op(ON, "click", "", 7) }, &TGATES, &out, OutS.add);
    try tt.expectEqual(wm(out.list.items[r4].handlers[0].deps), wm(t.handlers[2].deps));
    // A relative base with no base around it joins to the scope: `a.sub`.
    const r2 = try CS.compile(tt.allocator, &.{ scopeOp("\x01a"), op(KEYED, "\x02c:sub", "", 0), el("i", 0), op(ON, "click c.n", "", 6) }, &TGATES, &out, OutS.add);
    try tt.expectEqual(rd[5].deps, wm(out.list.items[r2].handlers[0].deps) & (rd[5].deps | rd[6].deps));
    // Without sets the base is a plain scope.
    var outn = OutN{};
    defer outn.deinit();
    const r3 = try CN.compile(tt.allocator, &.{ op(KEYED, "\x02c:/rows[].c", "", 0), el("i", 0), op(ON, "click c.n", "", 6) }, &TGATES, &outn, OutN.add);
    try tt.expectEqual(@as(usize, 0), outn.list.items[r3].slots.len);
}

test "a named write base (CB1): a name joins to the token of its first segment only, `tally` is not `tallyX`; no token of that name: every token; a nested named base resolves through the outer one" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    // The read paths: items[].tally.count, items[].tallyX.count, items[].tally.zz, items[].tallyX.zz.
    const r0 = try CS.compile(tt.allocator, &.{ el("i", 4), op(TEXT_OF, "", "items[].tally.count", 1), op(TEXT_OF, "", "items[].tallyX.count", 2), op(TEXT_OF, "", "items[].tally.zz", 3), op(TEXT_OF, "", "items[].tallyX.zz", 4) }, &TGATES, &out, OutS.add);
    const rd = out.list.items[r0].holes;
    const all = rd[0].deps | rd[1].deps | rd[2].deps | rd[3].deps;
    // base("tally:/items[].tally tallyX:/items[].tallyX", div[b(click tally.count), b(click tallyX.count),
    //   b(click zz), base("x:tallyX.count", i(click x)), base("x:tally y:tallyX", u(click x.count))])
    const r = try CS.compile(tt.allocator, &.{ scopeOp("\x01items"), op(KEYED, "\x02tally:/items[].tally tallyX:/items[].tallyX", "", 0), el("div", 5), el("b", 0), op(ON, "click tally.count", "", 5), el("b", 0), op(ON, "click tallyX.count", "", 6), el("b", 0), op(ON, "click zz", "", 7), op(KEYED, "\x02x:tallyX.count", "", 0), el("i", 0), op(ON, "click x", "", 8), op(KEYED, "\x02x:tally y:tallyX", "", 0), el("u", 0), op(ON, "click x.count", "", 9) }, &TGATES, &out, OutS.add);
    const hs = out.list.items[r].handlers;
    // `tally.count` is `items[].tally.count` alone, and `tallyX.count` `items[].tallyX.count` alone.
    try tt.expectEqual(rd[0].deps, wm(hs[0].deps) & all);
    try tt.expectEqual(rd[1].deps, wm(hs[1].deps) & all);
    // `zz` names no bind: it joins to both paths (wide, never wrong).
    try tt.expectEqual(rd[2].deps | rd[3].deps, wm(hs[2].deps) & all);
    // In `x:tallyX.count`, `x` is `items[].tallyX.count`; in `x:tally y:tallyX`, `x.count` is `items[].tally.count`.
    try tt.expectEqual(rd[1].deps, wm(hs[3].deps) & all);
    try tt.expectEqual(rd[0].deps, wm(hs[4].deps) & all);
}

test "under a write base a relative read name joins to the base, not to the label scope: a hole token and a label scope; \"\" stays the label scope (AW14b rule R)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    // The read paths: rows[].c.n, rows[].c.k.
    const r0 = try CS.compile(tt.allocator, &.{ el("i", 2), op(TEXT_OF, "", "rows[].c.n", 1), op(TEXT_OF, "", "rows[].c.k", 2) }, &TGATES, &out, OutS.add);
    const rd = out.list.items[r0].holes;
    // scope("title rows rows.c", base("c:/rows[].c", div[{c.n}, scope("c.n", p[{""}, scope("c.k", {""})]), {""}]))
    const r = try CS.compile(tt.allocator, &.{ scopeOp("\x01title rows rows.c"), op(KEYED, "\x02c:/rows[].c", "", 0), el("div", 3), op(TEXT_OF, "", "c.n", 1), scopeOp("\x01c.n"), el("p", 2), op(TEXT_OF, "", "", 2), scopeOp("\x01c.k"), op(TEXT_OF, "", "", 3), op(TEXT_OF, "", "", 4) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    // The hole token `c.n` and the label scope `c.n` read `rows[].c.n` alone.
    try tt.expectEqual(rd[0].deps, t.holes[0].deps);
    try tt.expectEqual(rd[0].deps, t.holes[1].deps);
    // The label scope `c.k` in the scope `c.n` joins to the base too: `rows[].c.k`, not `rows[].c.n.c.k`.
    try tt.expectEqual(rd[1].deps, t.holes[2].deps);
    // "" is the label scope, as without the base.
    const r1 = try CS.compile(tt.allocator, &.{ scopeOp("\x01title rows rows.c"), el("p", 1), op(TEXT_OF, "", "", 1) }, &TGATES, &out, OutS.add);
    try tt.expectEqual(out.list.items[r1].holes[0].deps, t.holes[3].deps);
    // A write of `rows[].c.n` calls the hole `n`; a write of `title` or `rows[].c.k` does not.
    const rw = try CS.compile(tt.allocator, &.{ el("div", 3), el("b", 0), op(ON, "click /rows[].c.n", "", 5), el("b", 0), op(ON, "click /title", "", 6), el("b", 0), op(ON, "click /rows[].c.k", "", 7) }, &TGATES, &out, OutS.add);
    const hs = out.list.items[rw].handlers;
    try tt.expect(wm(hs[0].deps) & t.holes[0].deps != 0);
    try tt.expectEqual(@as(u64, 0), wm(hs[1].deps) & t.holes[0].deps);
    try tt.expectEqual(@as(u64, 0), wm(hs[2].deps) & t.holes[0].deps);
}

/// A write base (op KEYED, `n` 0, BASE_MARK) or a slot mark (SLOT_MARK) with its text.
fn mark(a: []const u8) TOp {
    return .{ .code = KEYED, .n = 0, .a = .{ .s = a } };
}

/// The read sets of the absolute paths `p.k`, `p.md.k`, `p.md.mv`, `p.md.c.k` and `p.mv`, and
/// the write sets of handlers that write them.
const SlotPaths = struct { pk: u64, pmdk: u64, pmdmv: u64, pmdck: u64, pmv: u64, w_pmdk: u64 };
fn slotPaths(out: *OutS) !SlotPaths {
    const r = try CS.compile(tt.allocator, &.{ el("i", 5), op(ON, "click /p.md.k", "", 6), op(TEXT_OF, "", "p.k", 1), op(TEXT_OF, "", "p.md.k", 2), op(TEXT_OF, "", "p.md.mv", 3), op(TEXT_OF, "", "p.md.c.k", 4), op(TEXT_OF, "", "p.mv", 5) }, &TGATES, out, OutS.add);
    const h = out.list.items[r].holes;
    return .{ .pk = h[0].deps, .pmdk = h[1].deps, .pmdmv = h[2].deps, .pmdck = h[3].deps, .pmv = h[4].deps, .w_pmdk = wm(out.list.items[r].handlers[0].deps) };
}

test "slot content (op KEYED, n 0, byte 3): a write base with an id keeps a frame; the slot mark of that id reads and writes in the frame's scope and base, not the component's (JF7)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const ps = try slotPaths(&out);
    const all = ps.pk | ps.pmdk | ps.pmdmv | ps.pmdck | ps.pmv;
    // scope("name p", base("/p", base("md" id P, slot(P, <b on click k>{k}</b>)))): the app's
    // use of P, P's use of Mid with content, and P's content in Mid's tree.
    const r = try CS.compile(tt.allocator, &.{ scopeOp("\x01name p"), mark("\x02/p"), mark("\x02md\x00P"), mark("\x03P"), el("b", 1), op(ON, "click k", "", 5), op(TEXT_OF, "", "k", 1) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    try tt.expectEqual(@as(usize, 0), t.slots.len);
    // The hole reads `p.k` and the handler writes it, as inline in P.
    try tt.expectEqual(ps.pk, t.holes[0].deps);
    try tt.expectEqual(ps.pk, wm(t.handlers[0].deps) & all);
    // A write of `p.md.k` (Mid's state) does not call the hole.
    try tt.expectEqual(@as(u64, 0), ps.w_pmdk & t.holes[0].deps);
    // Mutant (no mark: a plain scope, as an engine before JF7): `k` joins Mid's base `p.md`.
    const rm = try CS.compile(tt.allocator, &.{ scopeOp("\x01name p"), mark("\x02/p"), mark("\x02md\x00P"), mark(""), el("b", 1), op(ON, "click k", "", 5), op(TEXT_OF, "", "k", 1) }, &TGATES, &out, OutS.add);
    try tt.expectEqual(ps.pmdk, out.list.items[rm].holes[0].deps);
}

test "slot content under named write bases (CB1): the frame keeps the named base; the slot mark restores it, so a name joins to the token of its first segment only" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const ps = try slotPaths(&out);
    const all = ps.pk | ps.pmdk | ps.pmdmv | ps.pmdck | ps.pmv;
    // The app's use of P binds `k:/p.k md:/p.md`; P's use of Mid binds `mv:md.mv c:md.c` (frame P).
    // In Mid's tree `{mv}`; in P's content `{k}`, `{md.k}` and a click of `md.k`.
    const r = try CS.compile(tt.allocator, &.{ scopeOp("\x01name p"), mark("\x02k:/p.k md:/p.md"), mark("\x02mv:md.mv c:md.c\x00P"), el("div", 2), op(TEXT_OF, "", "mv", 1), mark("\x03P"), el("b", 2), op(ON, "click md.k", "", 5), op(TEXT_OF, "", "k", 2), op(TEXT_OF, "", "md.k", 3) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    // Mid's `mv` is `p.md.mv` alone (its token, through P's `md`).
    try tt.expectEqual(ps.pmdmv, t.holes[0].deps & all);
    // P's content: `k` is `p.k`, `md.k` is `p.md.k`, not joined to Mid's base.
    try tt.expectEqual(ps.pk, t.holes[1].deps & all);
    try tt.expectEqual(ps.pmdk, t.holes[2].deps & all);
    try tt.expectEqual(ps.pmdk, wm(t.handlers[0].deps) & all);
}

test "slot content: forwarded roots find the nearest frame of their own owner; the mark drops the frames inside it (JF7)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const ps = try slotPaths(&out);
    const all = ps.pk | ps.pmdk | ps.pmdmv | ps.pmdck | ps.pmv;
    // P's use of Mid (frame P), Mid's use of Card (frame Mid); in Card's tree two sibling
    // roots: Mid's content `<u>{mv}</u>` and P's content (forwarded by Mid) `<b on click k>{k}</b>`.
    const r = try CS.compile(tt.allocator, &.{ scopeOp("\x01name p"), mark("\x02/p"), mark("\x02md\x00P"), mark("\x02c\x00Mid"), el("div", 2), mark("\x03Mid"), el("u", 1), op(TEXT_OF, "", "mv", 1), mark("\x03P"), el("b", 1), op(ON, "click k", "", 5), op(TEXT_OF, "", "k", 2) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    try tt.expectEqual(ps.pmdmv, t.holes[0].deps);
    try tt.expectEqual(ps.pk, t.holes[1].deps);
    try tt.expectEqual(ps.pk, wm(t.handlers[0].deps) & all);
    // Inside Mid's content the frames inside Mid's (Card's) are gone, P's stays: a slot mark
    // of P there finds P.
    const r2 = try CS.compile(tt.allocator, &.{ scopeOp("\x01name p"), mark("\x02/p"), mark("\x02md\x00P"), mark("\x02c\x00Mid"), mark("\x03Mid"), mark("\x03P"), el("b", 1), op(TEXT_OF, "", "k", 2) }, &TGATES, &out, OutS.add);
    try tt.expectEqual(ps.pk, out.list.items[r2].holes[0].deps);
}

test "slot content: a slot mark with no frame of its owner makes every set all (wide, never stale) (JF7)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    // No frame at all, and a frame of another owner only.
    const heads = [_][]const TOp{
        &.{ scopeOp("\x01name p"), mark("\x02/p"), mark("\x03P") },
        &.{ scopeOp("\x01name p"), mark("\x02/p"), mark("\x02md\x00Mid"), mark("\x03P") },
    };
    for (heads) |head| {
        var ops: [16]TOp = undefined;
        @memcpy(ops[0..head.len], head);
        const body = [_]TOp{ el("b", 1), op(ON, "click k", "", 5), op(TEXT_OF, "", "k", 1) };
        @memcpy(ops[head.len..][0..body.len], &body);
        const t = out.list.items[try CS.compile(tt.allocator, ops[0 .. head.len + body.len], &TGATES, &out, OutS.add)];
        try tt.expectEqual(compile.ALL, t.holes[0].deps);
        try tt.expectEqual(compile.ALL, t.handlers[0].deps);
    }
}

test "slot content: a write base with an id and no paths (a use of the whole state) keeps the base around it (JF7)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const ps = try slotPaths(&out);
    const all = ps.pk | ps.pmdk | ps.pmdmv | ps.pmdck | ps.pmv;
    // base("/p", base("" id P, div[<i on click k/>, slot(P, <b on click k/>)])).
    const r = try CS.compile(tt.allocator, &.{ scopeOp("\x01name p"), mark("\x02/p"), mark("\x02\x00P"), el("div", 2), el("i", 0), op(ON, "click k", "", 5), mark("\x03P"), el("b", 0), op(ON, "click k", "", 6) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    try tt.expectEqual(ps.pk, wm(t.handlers[0].deps) & all);
    try tt.expectEqual(ps.pk, wm(t.handlers[1].deps) & all);
}

test "slot content: the label table of the component does not cross the slot mark; the owner's table after it names the masks (JF7)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const ps = try slotPaths(&out);
    // P's table `k md`, P's use of Mid, Mid's table `mv c`; two content roots of P, the first
    // with no table of its own, the second with P's table: each reads the mask `1`.
    const r = try CS.compile(tt.allocator, &.{ scopeOp("\x01name p"), mark("\x02/p"), table("k md"), mark("\x02md\x00P"), table("mv c"), el("div", 2), mark("\x03P"), el("b", 1), op(TEXT_OF, "", "1", 1), mark("\x03P"), table("k md"), el("u", 1), op(TEXT_OF, "", "1", 2) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    // No table: all (read over Mid's table, bit 0 would be `mv`).
    try tt.expectEqual(compile.ALL, t.holes[0].deps);
    try tt.expectEqual(ps.pk, t.holes[1].deps);
}

test "slot content: the frames cross into a switch child in its context; the mark drops the frames inside its owner's, so the context stays short (JF7)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const ps = try slotPaths(&out);
    const all = ps.pk | ps.pmdk | ps.pmdmv | ps.pmdck | ps.pmv;
    const child = [_]TOp{ mark("\x03P"), el("b", 1), op(ON, "click k", "", 7), op(TEXT_OF, "", "k", 8) };
    // A switch in Card's tree under frames P and Mid: its child holds P's content.
    const r = try CS.compile(tt.allocator, &.{ scopeOp("\x01name p"), mark("\x02/p"), mark("\x02md\x00P"), mark("\x02c\x00Mid"), op(SWITCH, "", "", 3) }, &TGATES, &out, OutS.add);
    const ct = try childOf(&out, out.list.items[r], 0, &child, true);
    try tt.expectEqual(ps.pk, ct.holes[0].deps);
    try tt.expectEqual(ps.pk, wm(ct.handlers[0].deps) & all);
    // A frame with a long scope (Mid's use under a scope of 500 bytes) inside P's: after P's
    // slot mark the switch's context holds P's state alone, under CTX_MAX.
    const long: [501]u8 = [_]u8{1} ++ @as([500]u8, @splat('a'));
    const r2 = try CS.compile(tt.allocator, &.{ scopeOp("\x01name p"), mark("\x02/p"), mark("\x02md\x00P"), scopeOp(&long), mark("\x02c\x00Mid"), mark("\x03P"), op(SWITCH, "", "", 3) }, &TGATES, &out, OutS.add);
    const ct2 = try childOf(&out, out.list.items[r2], 0, &.{ el("b", 1), op(ON, "click k", "", 7), op(TEXT_OF, "", "k", 8) }, true);
    try tt.expectEqual(ps.pk, ct2.holes[0].deps);
    try tt.expectEqual(ps.pk, wm(ct2.handlers[0].deps) & all);
    CS.SEED = 0;
}

test "a pair scope (`rows|sel`): the each under it reads its keys from the left and its selection from the right; a select writes the right, an on_list the left; the rest is both (W2)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const r = try CS.compile(tt.allocator, &.{ el("div", 1), scopeOp("\x01rows|sel"), op(EACH_SEL, "", "", 3), el("li", 1), op(ON_SELECT, "click", "", 5), op(ON_UP, "input", "", 6), op(TEXT_OF, "", "", 4) }, &TGATES, &out, OutS.add);
    const sl = out.list.items[r].slots[0];
    const item = out.list.items[sl.child];
    const r2 = try CS.compile(tt.allocator, &.{ el("i", 2), op(TEXT_OF, "", "rows", 1), op(TEXT_OF, "", "sel", 2) }, &TGATES, &out, OutS.add);
    const t2 = out.list.items[r2];
    try tt.expectEqual(t2.holes[0].deps, sl.keys_deps);
    try tt.expectEqual(t2.holes[1].deps, sl.deps);
    try tt.expectEqual(t2.holes[0].deps | t2.holes[1].deps, item.holes[0].deps);
    try tt.expectEqual(t2.holes[1].deps, wm(item.handlers[0].deps));
    try tt.expectEqual(t2.holes[0].deps, wm(item.handlers[1].deps));
}

test "a subscription without a set in its n writes the labels of its scope, or all at the root (W3)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    var sub = op(SUB, "port", "ping", 5);
    sub.n = 0;
    const r = try CS.compile(tt.allocator, &.{ el("div", 2), scopeOp("\x01total"), sub, op(TEXT_OF, "", "total", 1) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    try tt.expectEqual(t.holes[0].deps, wm(t.subs[0].deps));
    const r2 = try CS.compile(tt.allocator, &.{ el("div", 1), sub }, &TGATES, &out, OutS.add);
    try tt.expectEqual(compile.ALL, CS.writeMask(out.list.items[r2].subs[0].deps));
}

test "the task node of a `View.effect` branch (a switch of n 2) writes the label scope around the switch; of n 0 and 1, all (X1)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    var sub = op(SUB, "task", " ", 5);
    sub.n = 0;
    for ([_]u32{ 0, 1, 2 }) |n| {
        var sw = op(SWITCH, "", "", 3);
        sw.n = n;
        const r = try CS.compile(tt.allocator, &.{ el("div", 2), scopeOp("\x01total"), sw, op(TEXT_OF, "", "total", 1) }, &TGATES, &out, OutS.add);
        const t = out.list.items[r];
        try tt.expectEqual(n != 0, t.slots[0].once);
        // The engine compiles the branch in the switch's label context (`SEED`, LC1): a
        // `View.effect` branch is bounded by its scope.
        CS.SEED = t.slots[0].ctx;
        const b = try CS.compile(tt.allocator, &.{sub}, &TGATES, &out, OutS.add);
        try tt.expectEqual(@as(u32, 0), CS.SEED);
        const want = if (n == 2) t.holes[0].deps else compile.ALL;
        try tt.expectEqual(want, wm(out.list.items[b].subs[0].deps));
    }
    // With no scope around the switch, all: no context.
    var sw = op(SWITCH, "", "", 3);
    sw.n = 2;
    const r = try CS.compile(tt.allocator, &.{ el("div", 1), sw }, &TGATES, &out, OutS.add);
    try tt.expectEqual(@as(u32, 0), out.list.items[r].slots[0].ctx);
    const b = try CS.compile(tt.allocator, &.{sub}, &TGATES, &out, OutS.add);
    try tt.expectEqual(compile.ALL, out.list.items[b].subs[0].deps);
}

/// Compile `child` as the engine compiles the child of slot `si` of template `t` (LC1:
/// seeded with the slot's label context); `seed` false: as before LC1 (the mutant).
fn childOf(out: *OutS, t: CS.Template, si: usize, child: []const TOp, seed: bool) !CS.Template {
    CS.SEED = if (seed) t.slots[si].ctx else 0;
    return out.list.items[try CS.compile(tt.allocator, child, &TGATES, out, OutS.add)];
}

test "the child of a switch, await or derive compiles in the label context of its slot: a relative name reads and writes as inline; the empty label stays all at its root; its own scopes bound it (LC1)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    // scope("box", div[{n}, {k}, switch, await(<p/>), derive]): reads box.n, box.k.
    var aw = op(compile.AWAIT, "", "", 4);
    aw.act = 4;
    const r = try CS.compile(tt.allocator, &.{ scopeOp("\x01box"), el("div", 5), op(TEXT_OF, "", "n", 1), op(TEXT_OF, "", "k", 2), op(SWITCH, "", "", 3), aw, el("p", 0), op(compile.DERIVE, "", "", 5) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    const box_n = t.holes[0].deps;
    const box_k = t.holes[1].deps;
    // One context for the three slots: a record equal to one kept is that one.
    try tt.expect(t.slots[0].ctx != 0);
    try tt.expectEqual(t.slots[0].ctx, t.slots[1].ctx);
    try tt.expectEqual(t.slots[0].ctx, t.slots[2].ctx);
    // The child: <b on click k>{k} {""} {/k} scope("c", {""} <i on click n>)</b>, and a handler with no labels.
    const child = [_]TOp{ el("b", 4), op(ON, "click k", "", 6), op(TEXT_OF, "", "k", 7), op(TEXT_OF, "", "", 8), op(TEXT_OF, "", "/k", 9), scopeOp("\x01c"), el("i", 1), op(ON, "click n", "", 10), op(TEXT_OF, "", "", 11) };
    for (0..3) |si| {
        const in_derive = si == 2;
        CS.IN_DERIVE = in_derive;
        defer CS.IN_DERIVE = false;
        const ct = try childOf(&out, t, si, &child, true);
        // A relative read and write resolve under `box`, as inline.
        try tt.expectEqual(box_k, ct.holes[0].deps);
        // (The slots read `box` itself, which a write of `box.k` wakes too.)
        try tt.expectEqual(box_k, wm(ct.handlers[0].deps) & (box_n | box_k));
        // The empty label at the child's root: all (a derive child: its value, DERIVE_PLACE).
        if (in_derive) try tt.expect(ct.holes[1].deps != compile.ALL and ct.holes[1].deps & (box_n | box_k) == 0) else try tt.expectEqual(compile.ALL, ct.holes[1].deps);
        // An absolute name stays from the root.
        try tt.expect(ct.holes[2].deps & box_k == 0);
        // A scope of its own (`c`, nested): `box.c`, and under it the empty label is that scope.
        const r_c = try CS.compile(tt.allocator, &.{ el("p", 1), op(TEXT_OF, "", "box.c.n", 1) }, &TGATES, &out, OutS.add);
        const c_n = out.list.items[r_c].holes[0].deps;
        try tt.expectEqual(c_n, wm(ct.handlers[1].deps) & (c_n | box_n | box_k));
        try tt.expect(ct.holes[3].deps != compile.ALL);
        // Mutant (no seed, as before LC1): the relative name is the root path `k`.
        const cm = try childOf(&out, t, si, &child, false);
        try tt.expect(cm.holes[0].deps != box_k);
        try tt.expect(wm(cm.handlers[0].deps) & box_k == 0);
    }
    CS.SEED = 0;
}

test "label context (LC1): a nested switch keeps the context of its branch; `/@part` stays absolute; an opaque scope crosses; a pair or no scope is no context" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const r = try CS.compile(tt.allocator, &.{ scopeOp("\x01box"), el("div", 3), op(TEXT_OF, "", "n", 1), op(TEXT_OF, "", "/@part", 2), op(SWITCH, "", "", 3) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    // The branch: scope("sub", switch): the inner switch's context is `box.sub`.
    const b = try childOf(&out, t, 0, &.{ scopeOp("\x01sub"), op(SWITCH, "", "", 4) }, true);
    const ib = try childOf(&out, b, 0, &.{ el("i", 0), op(ON, "click n", "", 5) }, true);
    const r_sub = try CS.compile(tt.allocator, &.{ el("p", 1), op(TEXT_OF, "", "box.sub.n", 1) }, &TGATES, &out, OutS.add);
    const sub_n = out.list.items[r_sub].holes[0].deps;
    try tt.expectEqual(sub_n, wm(ib.handlers[0].deps) & (sub_n | t.holes[0].deps | t.holes[1].deps));
    // A branch with a switch at its root: the same context as its own (one record).
    const b2 = try childOf(&out, t, 0, &.{op(SWITCH, "", "", 4)}, true);
    try tt.expectEqual(t.slots[0].ctx, b2.slots[0].ctx);
    // An await part's root `/@part` (AW5) wins over the context: the hole reads `@part` only.
    const part = try childOf(&out, t, 0, &.{ scopeOp("\x01/@part"), el("p", 1), op(TEXT_OF, "", "", 6) }, true);
    try tt.expectEqual(t.holes[1].deps, part.holes[0].deps);
    try tt.expect(part.holes[0].deps & t.holes[0].deps == 0);

    // A pair (`rows|sel`) around an each, and a switch right in its item: no context (the
    // sides do not cross; the branch reads at the root, as before LC1).
    var each = op(EACH, "", "", 7);
    each.keys = 7;
    const rp = try CS.compile(tt.allocator, &.{ el("div", 1), scopeOp("\x01rows|sel"), each, el("li", 1), op(SWITCH, "", "", 3) }, &TGATES, &out, OutS.add);
    const item = out.list.items[out.list.items[rp].slots[0].child];
    try tt.expectEqual(@as(u32, 0), item.slots[0].ctx);

    // Under a KEYED of a kind the host does not know, every set in the child is all too.
    const ro = try CS.compile(tt.allocator, &.{ .{ .code = KEYED, .n = 9, .a = .{ .s = "x" } }, op(SWITCH, "", "", 3) }, &TGATES, &out, OutS.add);
    const ob = try childOf(&out, out.list.items[ro], 0, &.{ el("i", 1), op(ON, "click /n", "", 5), op(TEXT_OF, "", "/n", 6) }, true);
    try tt.expectEqual(compile.ALL, ob.handlers[0].deps);
    try tt.expectEqual(compile.ALL, ob.holes[0].deps);

    // No scope around the switch: no context.
    const rn = try CS.compile(tt.allocator, &.{op(SWITCH, "", "", 3)}, &TGATES, &out, OutS.add);
    try tt.expectEqual(@as(u32, 0), out.list.items[rn].slots[0].ctx);
    CS.SEED = 0;
}

test "writer tokens: a handler's `>path` labels and the leading tokens of a task node's `b` give a writer list of sets made at compile time; the own set is empty; a group is one set; `>/` is all (X2b)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    // <div [click: writes busy; writers hits, busy, error, busy+error, /]> {hits} {busy} {error} {other}
    //   {task node: writers hits, busy+error; name "load", key "k"} {task node "sock" with no writers}
    const r = try CS.compile(tt.allocator, &.{ el("div", 7), op(ON, "click busy >hits >busy >error >busy+error >/", "", 5), op(ON, "click >other", "", 6), op(TEXT_OF, "", "hits", 1), op(TEXT_OF, "", "busy", 2), op(TEXT_OF, "", "error", 3), op(TEXT_OF, "", "other", 4), op(SUB, "task", ">hits >busy+error load >k", 7), op(SUB, "task", "sock k", 8), op(SUB, "port", ">x", 9) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    const hits = t.holes[0].deps;
    const busy = t.holes[1].deps;
    const err = t.holes[2].deps;
    const h = t.handlers[0];
    // Its own write: its labels less the writer tokens.
    try tt.expectEqual(busy, wm(h.deps));
    try tt.expectEqual(@as(usize, 1), CS.setIds(h.deps).len);
    // Its tasks: the empty own set, and writers in token order of its first act (the
    // second act's `>other` is no writer and no write).
    try tt.expectEqual(@as(u64, 0), CS.writeMask(h.reply));
    try tt.expectEqual(@as(usize, 0), CS.setIds(h.reply).len);
    try tt.expectEqual(@as(u64, 0), CS.writerSet(h.reply, 0));
    try tt.expectEqual(hits, wm(CS.writerSet(h.reply, 1)));
    try tt.expectEqual(busy, wm(CS.writerSet(h.reply, 2)));
    try tt.expectEqual(err, wm(CS.writerSet(h.reply, 3)));
    // A group is one set of both paths: one write, one refresh of both.
    try tt.expectEqual(busy | err, wm(CS.writerSet(h.reply, 4)));
    try tt.expectEqual(@as(usize, 2), CS.setIds(CS.writerSet(h.reply, 4)).len);
    try tt.expectEqual(compile.ALL, CS.writerSet(h.reply, 5));
    // Past the list: all.
    try tt.expectEqual(compile.ALL, CS.writerSet(h.reply, 6));
    // A task node: only its leading tokens (">k" after its name is its key).
    const s = t.subs[0];
    try tt.expectEqual(@as(u64, 0), CS.writeMask(s.deps));
    try tt.expectEqual(hits, wm(CS.writerSet(s.deps, 1)));
    try tt.expectEqual(busy | err, wm(CS.writerSet(s.deps, 2)));
    try tt.expectEqual(compile.ALL, CS.writerSet(s.deps, 3));
    // No writers: the old sets, whatever the tag.
    try tt.expectEqual(compile.ALL, t.subs[1].deps);
    try tt.expectEqual(compile.ALL, CS.writerSet(t.subs[1].deps, 2));
    // Only a task node has writer tokens: a port's argument is its name.
    try tt.expectEqual(compile.ALL, t.subs[2].deps);
    const r2 = try CS.compile(tt.allocator, &.{ scopeOp("\x01feed"), el("a", 0), op(ON, "click >items", "", 5) }, &TGATES, &out, OutS.add);
    const plain = out.list.items[r2].handlers[0];
    try tt.expectEqualStrings("feed.items", CS.pathAt(CS.setIds(CS.writerSet(plain.reply, 1))[0]));
    const scoped = try CS.compile(tt.allocator, &.{ scopeOp("\x01feed"), el("a", 0), op(ON, "click", "", 5) }, &TGATES, &out, OutS.add);
    const w = out.list.items[scoped].handlers[0].reply;
    try tt.expectEqual(w, CS.writerSet(w, 0));
    try tt.expectEqual(w, CS.writerSet(w, 3));
}

test "a handler's write labels follow its event after a space; the host gets the event alone; under a scope a handler without labels writes the scope (W2)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const r = try CS.compile(tt.allocator, &.{ el("div", 3), op(ON, "input draft todos", "", 5), op(ON, "input", "", 6), op(TEXT_OF, "", "draft", 1), op(TEXT_OF, "", "todos", 2), op(TEXT_OF, "", "filter", 3), scopeOp("\x01filter"), el("a", 0), op(ON, "click", "", 7) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    // Two ops of one event are one handler; its name has no labels.
    try tt.expectEqual(@as(usize, 1), t.handlers.len);
    try tt.expectEqualStrings("input", t.handlers[0].name);
    try tt.expectEqual(@as(u32, 2), t.handlers[0].len);
    // The second op has no labels outside any scope: all.
    try tt.expectEqual(compile.ALL, wm(t.handlers[0].deps));
    const r2 = try CS.compile(tt.allocator, &.{ el("div", 0), op(ON, "keydown draft todos", "", 5) }, &TGATES, &out, OutS.add);
    try tt.expectEqual(t.holes[0].deps | t.holes[1].deps, wm(out.list.items[r2].handlers[0].deps));
    const r3 = try CS.compile(tt.allocator, &.{ scopeOp("\x01filter"), el("a", 0), op(ON, "click", "", 7) }, &TGATES, &out, OutS.add);
    try tt.expectEqual(t.holes[2].deps, wm(out.list.items[r3].handlers[0].deps));
    // Its replies write the scope (its zoom); outside a scope, all, whatever its labels say.
    try tt.expectEqual(t.holes[2].deps, wm(out.list.items[r3].handlers[0].reply));
    try tt.expectEqual(compile.ALL, CS.writeMask(out.list.items[r2].handlers[0].reply));
}

test "without sets a label scope is a plain scope: no slot, so a sibling scope refreshes (W2)" {
    var out = OutN{};
    defer out.deinit();
    const r = try CN.compile(tt.allocator, &.{ el("div", 2), scopeOp("\x01settings"), el("button", 0), op(ON, "click", "", 5), scopeOp("\x01settings.theme"), el("p", 1), op(TEXT_OF, "", "", 1) }, &TGATES, &out, OutN.add);
    try tt.expectEqual(@as(usize, 0), out.list.items[r].slots.len);
    try tt.expectEqualStrings("click", out.list.items[r].handlers[0].name);
}

test "past 63 read paths the read paths share the last bit; a write of one of them wakes that bit, not all (W1, H1)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    var names: [70][4]u8 = undefined;
    var ops: [72]TOp = undefined;
    ops[0] = el("p", 71);
    for (0..70) |k| {
        const nm = try std.fmt.bufPrint(&names[k], "p{d}", .{k});
        ops[1 + k] = op(TEXT_OF, "", nm, 1);
    }
    ops[71] = op(TEXT_OF, "", "p0", 1);
    const r = try CS.compile(tt.allocator, ops[0..72], &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    try tt.expectEqual(@as(u64, 1) << 62, t.holes[62].deps);
    try tt.expectEqual(@as(u64, 1) << 63, t.holes[63].deps);
    try tt.expectEqual(@as(u64, 1) << 63, t.holes[69].deps);
    try tt.expectEqual(t.holes[0].deps, t.holes[70].deps);
    const r2 = try CS.compile(tt.allocator, &.{ el("b", 0), op(ON, "click", "p66", 5) }, &TGATES, &out, OutS.add);
    try tt.expectEqual(@as(u64, 1) << 63, CS.writeMask(out.list.items[r2].handlers[0].deps));
    try tt.expectEqual(@as(u32, 70), CS.readPaths());
}

test "70 write paths: a write of path 70 is a set of its own, not all, and wakes only its reader (H1)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    // 70 buttons, button k writes `w<k>`, then two holes: one reads `w69`, one `w0`.
    var names: [70][4]u8 = undefined;
    var ops: [144]TOp = undefined;
    ops[0] = el("div", 73);
    for (0..70) |k| {
        const nm = try std.fmt.bufPrint(&names[k], "w{d}", .{k});
        ops[1 + 2 * k] = el("button", 0);
        ops[2 + 2 * k] = op(ON, "click", nm, @intCast(k));
    }
    ops[141] = op(TEXT_OF, "", "w69", 1);
    ops[142] = op(TEXT_OF, "", "w0", 2);
    ops[143] = op(TEXT_OF, "", "", 3);
    const r = try CS.compile(tt.allocator, ops[0..144], &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    try tt.expectEqual(@as(usize, 70), t.handlers.len);
    const w69 = t.handlers[69].deps;
    try tt.expect(w69 != compile.ALL and w69 != 0);
    try tt.expectEqual(@as(usize, 1), CS.setIds(w69).len);
    try tt.expectEqualStrings("w69", CS.pathAt(CS.setIds(w69)[0]));
    // Its reader and the hole with no labels (bit 63); not the reader of `w0`.
    try tt.expectEqual(t.holes[0].deps, wm(w69));
    try tt.expectEqual(compile.ALL, t.holes[2].deps);
    try tt.expectEqual(t.holes[0].deps | (@as(u64, 1) << 63), CS.writeMask(w69));
    try tt.expectEqual(t.holes[1].deps, wm(t.handlers[0].deps));
    try tt.expect(t.holes[0].deps & t.holes[1].deps == 0);
}

test "write sets: the acts of one event join theirs; a join with all is all, with nothing the other; a path once (H1)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const r = try CS.compile(tt.allocator, &.{ el("p", 4), op(ON, "click a b", "", 5), op(ON, "click b c", "", 6), op(ON, "input a", "", 7), op(ON, "input", "", 8), op(ON, "keydown d b", "", 9), op(TEXT_OF, "", "a", 1), op(TEXT_OF, "", "b", 2), op(TEXT_OF, "", "c", 3), op(TEXT_OF, "", "d", 4) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    const a = t.holes[0].deps;
    const b = t.holes[1].deps;
    const c = t.holes[2].deps;
    const click = t.handlers[0].deps;
    try tt.expectEqual(a | b | c, wm(click));
    try tt.expectEqual(@as(usize, 3), CS.setIds(click).len);
    // `input` has an act with no labels, no `b` and no scope: all.
    try tt.expectEqual(compile.ALL, t.handlers[1].deps);
    const g = tt.allocator;
    try tt.expectEqual(compile.ALL, CS.joinSets(g, click, compile.ALL));
    try tt.expectEqual(click, CS.joinSets(g, 0, click));
    try tt.expectEqual(click, CS.joinSets(g, click, 0));
    try tt.expectEqual(click, CS.joinSets(g, click, click));
    try tt.expectEqual(@as(u64, 0), CS.joinSets(g, 0, 0));
    // Two sets: a new one with the paths of both, `b` once.
    const kd = t.handlers[2].deps;
    const j = CS.joinSets(g, click, kd);
    try tt.expect(j != click and j != kd);
    try tt.expectEqual(@as(usize, 4), CS.setIds(j).len);
    try tt.expectEqual(a | b | c | t.holes[3].deps, wm(j));
    try tt.expectEqual(@as(u64, 0), CS.writeMask(0));
}

test "arm tables: `#b` and `#` tokens after token 0 give each act its count, base and arm sets; no `#b` (`7 #5`) or an act with no table: no arms; a branch compiled three times keeps its table once (V1)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    // Labels a b c. click: static a b c, base nothing, arm 0 a, arm 1 b c; input: no `#b`;
    // keydown: two acts, the second with no table.
    const ops = [_]TOp{ table("a b c"), el("p", 3), op(ON, "click", "7 #b0 #1 #6", 5), op(ON, "input", "7 #5", 6), op(ON, "keydown", "7 #b0 #1", 7), op(ON, "keydown", "6", 8), op(TEXT_OF, "", "1", 1), op(TEXT_OF, "", "2", 2), op(TEXT_OF, "", "4", 3) };
    const r = try CS.compile(tt.allocator, &ops, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    const h = t.handlers[0];
    // Token 0 stays the static set.
    try tt.expectEqual(t.holes[0].deps | t.holes[1].deps | t.holes[2].deps, wm(h.deps));
    try tt.expect(h.arms != 0);
    try tt.expectEqual(@as(u64, 3), CS.wid(h.arms));
    try tt.expectEqual(@as(u64, 0), CS.wid(h.arms + 1));
    try tt.expectEqual(t.holes[0].deps, wm(CS.wid(h.arms + 2)));
    try tt.expectEqual(t.holes[1].deps | t.holes[2].deps, wm(CS.wid(h.arms + 3)));
    try tt.expectEqual(@as(u32, 0), t.handlers[1].arms);
    try tt.expectEqual(@as(u32, 2), t.handlers[2].len);
    try tt.expectEqual(@as(u32, 0), t.handlers[2].arms);
    // The engine compiles a switch branch again each time it shows: the same table.
    for (0..2) |_| {
        const again = try CS.compile(tt.allocator, &ops, &TGATES, &out, OutS.add);
        try tt.expectEqual(h.arms, out.list.items[again].handlers[0].arms);
        try tt.expectEqual(h.deps, out.list.items[again].handlers[0].deps);
    }
}

test "a handler is drop self when every op of its event has n 1 (W4)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    var drop = op(ON, "click", "", 5);
    drop.n = 1;
    var drop2 = op(ON, "keydown", "", 6);
    drop2.n = 1;
    const r = try CS.compile(tt.allocator, &.{ el("b", 0), drop, drop2, op(ON, "keydown", "", 7) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    try tt.expectEqual(@as(usize, 2), t.handlers.len);
    try tt.expect(t.handlers[0].drop_self);
    // A second keydown op that is not drop self: the merged handler may change the list.
    try tt.expect(!t.handlers[1].drop_self);
}

test "a handler prevents (stops) when one op of its event has n 4 (8); the wire word carries them in bits 30 and 31 (JF4)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    var prevent = op(ON, "click", "", 5);
    prevent.n = compile.PREVENT_N;
    var stop = op(ON, "keydown", "", 7);
    stop.n = compile.STOP_N | 1;
    const r = try CS.compile(tt.allocator, &.{ el("b", 0), prevent, op(ON, "keydown", "", 6), stop, op(ON, "input", "", 8) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    try tt.expectEqual(@as(usize, 3), t.handlers.len);
    try tt.expect(t.handlers[0].prevent and !t.handlers[0].stop);
    // ORed over the acts of one event: the second keydown op has `|stop`.
    try tt.expect(!t.handlers[1].prevent and t.handlers[1].stop and !t.handlers[1].drop_self);
    try tt.expect(!t.handlers[2].prevent and !t.handlers[2].stop);
    try tt.expectEqual(@as(u32, 0x4000_0002), t.handlers[0].wire(2));
    try tt.expectEqual(@as(u32, 0x8000_0001), t.handlers[1].wire(1));
    try tt.expectEqual(@as(u32, 3), t.handlers[2].wire(3));
}

const CP = Compiler(TOp, TS, u32, tstr, .{ .output = .html, .gates = false, .sets = true, .pointer = true });
const OutP = OutOf(CP);

test "|outside of an op (n 128) is bit 26 of the handler word and mode bit 1024 (web-apis 3.9)" {
    var out = OutP{};
    defer out.deinit();
    defer CP.freePaths(tt.allocator);
    var outside = op(ON, "click", "", 5);
    outside.n = compile.OUTSIDE_N;
    const r = try CP.compile(tt.allocator, &.{ el("b", 0), outside, op(ON, "pointerdown", "", 6) }, &TGATES, &out, OutP.add);
    const t = out.list.items[r];
    try tt.expect(t.handlers[0].outside and !t.handlers[1].outside);
    try tt.expectEqual(@as(u32, 0x0400_0005), t.handlers[0].wire(5));
    try tt.expectEqual(@as(u32, 6), t.handlers[1].wire(6));
    try tt.expectEqual(@as(u32, 1024), t.handlers[0].modeWord() & ~@as(u32, 7));
}

test "a pointer handler keeps |capture, a samples reader and |lock of its ops (n 16, 32, 64); modeWord gives the Attr.On mode bits (EV1, EV7)" {
    var out = OutP{};
    defer out.deinit();
    defer CP.freePaths(tt.allocator);
    var capture = op(ON, "pointerdown", "", 5);
    capture.n = compile.CAPTURE_N | compile.PREVENT_N;
    var samples = op(ON, "pointermove", "", 6);
    samples.n = compile.SAMPLES_N | compile.STOP_N;
    var lock = op(ON, "pointerup", "", 7);
    lock.n = compile.LOCK_N;
    const r = try CP.compile(tt.allocator, &.{ el("b", 0), capture, samples, lock, op(ON, "click", "", 8) }, &TGATES, &out, OutP.add);
    const t = out.list.items[r];
    try tt.expectEqual(@as(usize, 4), t.handlers.len);
    try tt.expect(t.handlers[0].capture and !t.handlers[0].samples and !t.handlers[0].lock);
    try tt.expect(!t.handlers[1].capture and t.handlers[1].samples and !t.handlers[1].lock);
    try tt.expect(!t.handlers[2].capture and !t.handlers[2].samples and t.handlers[2].lock);
    try tt.expectEqual(@as(u32, 128 + 32), t.handlers[0].modeWord() & ~@as(u32, 7));
    try tt.expectEqual(@as(u32, 256 + 64), t.handlers[1].modeWord() & ~@as(u32, 7));
    try tt.expectEqual(@as(u32, 512), t.handlers[2].modeWord() & ~@as(u32, 7));
    try tt.expectEqual(@as(u32, 0), t.handlers[3].modeWord() & ~@as(u32, 7));
    // The ON op's handler word of the web and Blitz (EV2, EV3): bits 29, 28, 27 beside 30 and 31.
    try tt.expectEqual(@as(u32, 0x6000_0005), t.handlers[0].wire(5));
    try tt.expectEqual(@as(u32, 0x9000_0006), t.handlers[1].wire(6));
    try tt.expectEqual(@as(u32, 0x0800_0007), t.handlers[2].wire(7));
    try tt.expectEqual(@as(u32, 8), t.handlers[3].wire(8));
}

test "an each_with under a pair scope watches the shared side; in its items `@local` writes the left side and `@shared` the right; without a pair `@shared` is the field `shared` and the each watches all (W4, W6)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    var with = op(EACH_SEL, "", "", 3);
    with.n = 1;
    const r = try CS.compile(tt.allocator, &.{ el("div", 1), scopeOp("\x01rows|shared"), with, el("li", 0), op(ON, "click @local", "", 5), op(ON, "input @shared", "", 6) }, &TGATES, &out, OutS.add);
    const sl = out.list.items[r].slots[0];
    const item = out.list.items[sl.child];
    const r2 = try CS.compile(tt.allocator, &.{ el("i", 2), op(TEXT_OF, "", "rows", 1), op(TEXT_OF, "", "shared", 2) }, &TGATES, &out, OutS.add);
    const t2 = out.list.items[r2];
    try tt.expectEqual(t2.holes[0].deps, wm(item.handlers[0].deps));
    try tt.expectEqual(t2.holes[1].deps, wm(item.handlers[1].deps));
    try tt.expectEqual(t2.holes[1].deps, sl.deps);
    // Not under a pair: `@shared` names the field.
    const r3 = try CS.compile(tt.allocator, &.{ el("div", 1), with, el("li", 0), op(ON, "click @shared", "", 5) }, &TGATES, &out, OutS.add);
    const sl3 = out.list.items[r3].slots[0];
    try tt.expectEqual(t2.holes[1].deps, wm(out.list.items[sl3.child].handlers[0].deps));
    // Under a plain label scope the each watches all, not the scope `rows`, whose set misses
    // a write of the shared part (W6).
    const r5 = try CS.compile(tt.allocator, &.{ el("div", 1), scopeOp("\x01rows"), with, el("li", 0) }, &TGATES, &out, OutS.add);
    try tt.expectEqual(compile.ALL, out.list.items[r5].slots[0].deps);
    // A set in the op (boink: the outer fields its items read) under a label table: that set.
    var stated = op(EACH_SEL, "", "1 2", 3);
    stated.n = 1;
    const r4 = try CS.compile(tt.allocator, &.{ table("rows shared"), el("div", 1), stated, el("li", 0) }, &TGATES, &out, OutS.add);
    try tt.expect(out.list.items[r4].slots[0].deps != compile.ALL);
}

test "an item label `rows[].n` overlaps `rows`, `rows.n` and `rows.n.x`, not `rows.tags` or `sel`; it keeps the list before each `[]` (W6), at any depth (W7)" {
    for ([_][]const u8{ "rows", "rows.n", "rows.n.x", "rows[]", "rows[].n" }) |r| try tt.expect(compile.overlaps("rows[].n", r));
    for ([_][]const u8{ "rows.tags", "sel", "rowsx", "rows.nx" }) |r| try tt.expect(!compile.overlaps("rows[].n", r));
    try tt.expect(compile.overlaps("rows[]", "rows.tags"));
    try tt.expect(compile.keepsList("rows[].n", "rows"));
    try tt.expect(!compile.keepsList("rows[].n", "rows.n"));
    try tt.expect(!compile.keepsList("rows.n", "rows"));
    // Nested: `rows` and `rows.tags`; a write of whole tags lists keeps only `rows`.
    try tt.expect(compile.keepsList("rows[].tags[].x", "rows"));
    try tt.expect(compile.keepsList("rows[].tags[].x", "rows.tags"));
    try tt.expect(!compile.keepsList("rows[].tags", "rows.tags"));
    try tt.expect(!compile.keepsList("rows[].tags[].x", "rows.tags.x"));
}

test "`.writes(\"[].n\")` under `scope(\"rows\")` is the path `rows[].n`; its keys mask keeps `rows`, unless another label wakes it (W6)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    // An item scope `[].tags` under `rows` is `rows[].tags`, as a place `rows.tags`.
    const r = try CS.compile(tt.allocator, &.{ scopeOp("\x01rows"), el("div", 1), op(ON, "click [].n", "", 5), op(ON, "input [].n [].id", "", 6), scopeOp("\x01[].tags"), op(TEXT_OF, "", "", 1) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    const r2 = try CS.compile(tt.allocator, &.{ el("i", 4), op(TEXT_OF, "", "rows", 1), op(TEXT_OF, "", "rows.n", 2), op(TEXT_OF, "", "rows.tags", 3), op(TEXT_OF, "", "sel", 4) }, &TGATES, &out, OutS.add);
    const t2 = out.list.items[r2];
    const rows = t2.holes[0].deps;
    const n = t2.holes[1].deps;
    const tags = t2.holes[2].deps;
    // The item scope reads the path `rows[].tags`: as a place `rows.tags`.
    const r5 = try CS.compile(tt.allocator, &.{ el("b", 0), op(ON, "click rows.tags", "", 5) }, &TGATES, &out, OutS.add);
    try tt.expectEqual(rows | tags | t.holes[0].deps, wm(out.list.items[r5].handlers[0].deps));
    const w = t.handlers[0].deps;
    try tt.expect(wm(w) & t.holes[0].deps == 0);
    try tt.expectEqual(@as(usize, 1), CS.setIds(w).len);
    try tt.expectEqualStrings("rows[].n", CS.pathAt(CS.setIds(w)[0]));
    try tt.expect(CS.hasItems(w));
    try tt.expectEqual(rows | n, wm(w));
    const unlabelled: u64 = 1 << 63;
    try tt.expectEqual(n | unlabelled, CS.keysMask(w));
    // `[].id` is `rows[].id`, also kept (a key field: the check host sees that promise
    // broken). A plain `rows` in the same write wakes the keys.
    try tt.expect(CS.keysMask(t.handlers[1].deps) & rows == 0);
    const r3 = try CS.compile(tt.allocator, &.{ el("b", 0), op(ON, "click rows[].n rows", "", 5) }, &TGATES, &out, OutS.add);
    try tt.expect(CS.keysMask(out.list.items[r3].handlers[0].deps) & rows != 0);
    // A write with no item path: no item paths, and the keys mask is the write mask.
    const r4 = try CS.compile(tt.allocator, &.{ el("b", 0), op(ON, "click rows.n", "", 5) }, &TGATES, &out, OutS.add);
    try tt.expect(!CS.hasItems(out.list.items[r4].handlers[0].deps));
}

test "the quiet bit of every handler and task is cleared, except for `on_select` (up and quiet), also with no stated set, with and without sets (W7, C4c)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    var sub = op(SUB, "every", "10", 9);
    sub.n = 2;
    var sub2 = op(SUB, "every", "20", 10);
    sub2.n = 2 | 8;
    const r = try CS.compile(tt.allocator, &.{ el("div", 2), op(ON_AT, "input note", "", 1), op(ON_SELECT, "click", "", 2), op(ON_AT + ON_SHAPE - ON, "keydown", "", 3), sub, sub2 }, &TGATES, &out, OutS.add);
    const tm = out.list.items[r];
    try tt.expectEqual(@as(u8, 0), tm.handlers[0].mode);
    try tt.expectEqual(MODE_UP | MODE_QUIET, tm.handlers[1].mode);
    // No labels, no `b`, no label scope: cleared too since W7 (W6 kept it for the view flavor).
    try tt.expectEqual(MODE_SHAPE, tm.handlers[2].mode);
    try tt.expectEqual(@as(u8, 0), tm.subs[0].mode);
    try tt.expectEqual(@as(u8, 0), tm.subs[1].mode);
    var out2 = Out{};
    defer out2.deinit();
    const r2 = try run(&out2, &.{ el("input", 0), op(ON_AT, "input note", "", 1) });
    try tt.expectEqual(@as(u8, 0), out2.list.items[r2].handlers[0].mode);
}

test "`scope(\"@local\", ...)` in an item of an each_with under a pair: its handlers, their replies and its task writes write the item's side only (W6)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    var with = op(EACH_SEL, "", "", 3);
    with.n = 1;
    var task = op(SUB, "task", "", 7);
    task.n = 0;
    const r = try CS.compile(tt.allocator, &.{ el("div", 1), scopeOp("\x01rows|shared"), with, el("li", 1), op(ON, "click", "", 5), scopeOp("\x01@local"), el("b", 1), op(ON, "click", "", 6), task }, &TGATES, &out, OutS.add);
    const sl = out.list.items[r].slots[0];
    const item = out.list.items[sl.child];
    const r2 = try CS.compile(tt.allocator, &.{ el("i", 2), op(TEXT_OF, "", "rows", 1), op(TEXT_OF, "", "shared", 2) }, &TGATES, &out, OutS.add);
    const t2 = out.list.items[r2];
    const rows = t2.holes[0].deps;
    const shared = t2.holes[1].deps;
    // The li's handler, outside the `@local` scope, writes both sides; its reply too.
    try tt.expectEqual(rows | shared, wm(item.handlers[0].deps));
    try tt.expectEqual(rows | shared, wm(item.handlers[0].reply));
    // In the `@local` scope: the handler, its reply and the task write only `rows`.
    try tt.expectEqual(rows, wm(item.handlers[1].deps));
    try tt.expectEqual(rows, wm(item.handlers[1].reply));
    try tt.expectEqual(rows, wm(item.subs[0].deps));
}

/// An index mark (IX1): a label scope, `n` 1, whose token 0 is `#`.
fn ixMark(labels: []const u8) TOp {
    return .{ .code = KEYED, .n = compile.LABEL_SCOPE, .a = .{ .s = labels } };
}

/// <ul> [# /rows#] [=] {#each 2 rows} <li> {1 rows#} [# ^] {#each 3 rows.tags} <i>{4 rows#}</i>
/// {/each} {#each 5 rows.n} <b/> {/each} </li> {/each} </ul>
const IX_OPS = [_]TOp{
    el("ul", 1),
    ixMark("# /rows#"),
    ixMark("="),
    op(EACH, "", "/rows", 2),
    el("li", 3),
    op(TEXT_OF, "", "/rows#", 1),
    ixMark("# ^"),
    op(EACH, "", "/rows.tags", 3),
    el("i", 1),
    op(TEXT_OF, "", "/rows#", 4),
    op(EACH, "", "/rows.n", 5),
    el("b", 0),
};

test "an index mark sets `ix` and the read bit of its path on the each after it, which a stored mark between them keeps; `^` is IX_OUTER; an inner each does not inherit it; `/` is all; no sets: `ix` still (IX1)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const r = try CS.compile(tt.allocator, &IX_OPS, &TGATES, &out, OutS.add);
    const outer = out.list.items[r].slots[0];
    try tt.expectEqual(compile.IX_SELF, outer.ix);
    try tt.expect(outer.stored);
    const item = out.list.items[outer.child];
    // The bit of `rows#`, the one a hole labelled `/rows#` reads; not the list's.
    try tt.expectEqual(item.holes[0].deps, outer.ixDeps());
    try tt.expectEqual(@as(u32, 1), @popCount(outer.ixDeps()));
    try tt.expect(outer.ixDeps() & outer.keys_deps == 0);
    // No write of the list reaches it: only the index pass calls it.
    const w = try CS.compile(tt.allocator, &.{ el("p", 0), op(ON, "click /rows", "", 9) }, &TGATES, &out, OutS.add);
    try tt.expect(CS.writeMask(out.list.items[w].handlers[0].deps) & outer.ixDeps() == 0);
    try tt.expect(CS.writeMask(out.list.items[w].handlers[0].deps) & outer.keys_deps != 0);
    // `# ^`: the inner each's items read the outer index; it names no path of its own.
    try tt.expectEqual(@as(usize, 2), item.slots.len);
    try tt.expectEqual(compile.IX_OUTER, item.slots[0].ix);
    try tt.expectEqual(compile.IX_ALL, item.slots[0].ix_bit);
    try tt.expect(!item.slots[0].stored);
    // The each after it has no mark: none is left over.
    try tt.expectEqual(@as(u8, 0), item.slots[1].ix);
    // Both, in the marked form (`n` 0): `# /` reads all.
    const r2 = try CS.compile(tt.allocator, &.{ el("ul", 1), scopeOp("\x01# / ^"), op(EACH, "", "", 2), el("li", 0) }, &TGATES, &out, OutS.add);
    const all = out.list.items[r2].slots[0];
    try tt.expectEqual(compile.IX_SELF | compile.IX_OUTER, all.ix);
    try tt.expectEqual(compile.ALL, all.ixDeps());

    // A host without sets reads the bits too.
    var outn = Out{};
    defer outn.deinit();
    const rn = try C.compile(tt.allocator, &IX_OPS, &TGATES, &outn, Out.add);
    const on = outn.list.items[rn].slots[0];
    try tt.expectEqual(compile.IX_SELF, on.ix);
    try tt.expect(on.stored);
    try tt.expectEqual(compile.IX_OUTER, outn.list.items[on.child].slots[0].ix);
    try tt.expectEqual(@as(u8, 0), outn.list.items[on.child].slots[1].ix);
    // A gated each (a gate, a stored mark, the each: `Lift.each_eq`) takes the mark before the gate.
    var gate = op(EACH_SEL, "", "", 0);
    gate.n = GATE_N;
    const rg = try C.compile(tt.allocator, &.{ el("ul", 1), ixMark("# /rows#"), gate, ixMark("="), op(EACH, "", "", 2), el("li", 0) }, &TGATES, &outn, Out.add);
    const g = outn.list.items[rg].slots[0];
    try tt.expect(g.gated);
    try tt.expectEqual(compile.IX_SELF, g.ix);
}

test "a refused tag is boink-refused with its attributes, holes, handlers and children; a refused attribute name goes" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{
        el("div", 2),
        el("p><img src=/ onerror=a", 2),
        op(STATIC, "title", "t", 0),
        op(STATIC, "x onclick", "a", 0),
        op(ATTR, "lang", "", 5),
        op(ATTR, "x\" y=\"", "", 6),
        op(BOOL, "x><b", "", 7),
        op(ON, "click", "", 8),
        op(TEXT_OF, "", "", 9),
        el("b", 0),
        el("i", 0),
    });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<div><boink-refused title=\"t\"><!----><b></b></boink-refused><i></i></div>", tm.html);
    try tt.expectEqual(@as(usize, 2), tm.holes.len);
    try tt.expectEqual(@as(u32, 5), tm.holes[0].f);
    try tt.expectEqual(@as(u32, 9), tm.holes[1].f);
    try tt.expectEqual(@as(usize, 1), tm.handlers.len);
    try tt.expectEqual(tm.holes[0].ref, tm.handlers[0].ref);
}

test "a flag, attribute or property hole whose name is no name makes no hole and no ref" {
    var out = Out{};
    defer out.deinit();
    // Alone on its element: the element is static, with the refs of a plain `p` (none of its own).
    const plain = out.list.items[try run(&out, &.{ el("div", 1), el("p", 0) })];
    for ([_]u8{ BOOL, ATTR, compile.PROP }) |code| {
        const r = try run(&out, &.{ el("div", 1), el("p", 0), op(code, "x><b", "", 7) });
        const tm = out.list.items[r];
        try tt.expectEqualStrings("<div><p></p></div>", tm.html);
        try tt.expectEqual(@as(usize, 0), tm.holes.len);
        try tt.expectEqual(plain.nrefs, tm.nrefs);
        try tt.expectEqualSlices(u32, plain.refs, tm.refs);
    }
    // Beside a hole with a name: that one alone.
    const r = try run(&out, &.{ el("p", 0), op(ATTR, "x y", "", 5), op(compile.PROP, "a\"b", "", 6), op(ATTR, "lang", "", 7), op(BOOL, "=", "", 8) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 1), tm.holes.len);
    try tt.expectEqual(@as(u32, 7), tm.holes[0].f);
    try tt.expectEqual(HOLE_ATTR, tm.holes[0].kind);
}

test "no name makes markup: 18,720 elements" {
    const alphabet = "a\"=><!- ";
    var n: usize = 0;
    for (1..5) |len| {
        for (0..std.math.pow(usize, alphabet.len, len)) |k| {
            var out = Out{};
            defer out.deinit();
            var word: [5]u8 = "x    ".*;
            var d = k;
            for (word[1 .. len + 1]) |*c| {
                c.* = alphabet[d % alphabet.len];
                d /= alphabet.len;
            }
            const w = word[0 .. len + 1];
            // Only `x`, `a`, `!` and `-` are in a name that is kept.
            const kept = std.mem.indexOfAny(u8, w, "\"=>< ") == null;
            const t = if (kept) w else "boink-refused";
            var buf: [4][64]u8 = undefined;
            const name = if (kept) try std.fmt.bufPrint(&buf[0], " {s}=\"v\"", .{w}) else "";
            const spaced = if (kept) try std.fmt.bufPrint(&buf[1], " {s}=\" y=\"", .{w}) else "";
            const r = [4]u32{
                try run(&out, &.{ el(w, 1), op(TEXT, "t", "", 0) }),
                try run(&out, &.{ el("div", 1), op(STATIC, w, "v", 0), op(TEXT, "t", "", 0) }),
                try run(&out, &.{ el("div", 1), op(STATIC, w, " y=", 0), op(TEXT, "t", "", 0) }),
                try run(&out, &.{ el("input", 0), op(STATIC, w, "v", 0) }),
            };
            const want = [4][]const u8{
                try std.fmt.bufPrint(&buf[2], "<{s}>t</{s}>", .{ t, t }),
                try std.fmt.allocPrint(tt.allocator, "<div{s}>t</div>", .{name}),
                try std.fmt.allocPrint(tt.allocator, "<div{s}>t</div>", .{spaced}),
                try std.fmt.bufPrint(&buf[3], "<input{s}>", .{name}),
            };
            defer for (want[1..3]) |s| tt.allocator.free(s);
            for (r, want) |i, s| try tt.expectEqualStrings(s, out.list.items[i].html);
            n += 4;
        }
    }
    try tt.expectEqual(@as(usize, 18720), n);
}

const CG = Compiler(TOp, TS, u32, tstr, .{ .output = .html, .gates = true, .debug = true });
const OutG = OutOf(CG);
var told: u32 = 0;
fn tellRefused(what: []const u8, name: []const u8, value: []const u8) void {
    _ = .{ name, value };
    if (std.mem.indexOf(u8, what, "deeper than 512") != null) told += 1;
}

/// A chain of `n` nested elements: n - 1 divs, then an `i` (a chain of one is the `i` alone).
fn chain(n: usize) ![]TOp {
    const ops = try tt.allocator.alloc(TOp, n);
    for (ops, 0..) |*o, k| o.* = if (k + 1 == n) el("i", 0) else el("div", 1);
    return ops;
}

test "D1: a template 513 levels deep leaves out the level 513 and tells refused; 512 levels pass" {
    const was = compile.refused;
    defer compile.refused = was;
    compile.refused = tellRefused;
    for ([_]usize{ 512, 513, 600 }) |depth| {
        const ops = try chain(depth);
        defer tt.allocator.free(ops);
        var out = OutG{};
        defer out.deinit();
        told = 0;
        const tm = out.list.items[try CG.compile(tt.allocator, ops, &TGATES, &out, OutG.add)];
        const kept = @min(depth, 512);
        // The html is the kept divs open and closed, and the `i` only when it is within the cap.
        var want = std.ArrayList(u8).empty;
        defer want.deinit(tt.allocator);
        for (0..kept) |_| try want.appendSlice(tt.allocator, "<div>");
        if (depth <= 512) {
            want.shrinkRetainingCapacity(want.items.len - "<div>".len);
            try want.appendSlice(tt.allocator, "<i></i>");
        }
        for (0..kept - 1) |_| try want.appendSlice(tt.allocator, "</div>");
        if (depth > 512) try want.appendSlice(tt.allocator, "</div>");
        try tt.expectEqualStrings(want.items, tm.html);
        try tt.expectEqual(@as(u32, if (depth > 512) 1 else 0), told);
    }
}
