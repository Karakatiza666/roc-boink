//! Tests of the HTML (block host) output of the shared template compiler (compile.zig), moved from platforms/shpadoinkle/host/compile.zig.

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
const ON_UP = compile.ON_UP;
const ON_AT = compile.ON_AT;
const ON_SELECT = compile.ON_SELECT;
const ON_SHAPE = compile.ON_SHAPE;
const HOLE_ATTR = compile.HOLE_ATTR;
const HOLE_BOOL = compile.HOLE_BOOL;
const HOLE_STYLE = compile.HOLE_STYLE;
const SLOT_EACH = compile.SLOT_EACH;
const SLOT_SHOW = compile.SLOT_SHOW;
const SLOT_SWITCH = compile.SLOT_SWITCH;
const SLOT_KEYED = compile.SLOT_KEYED;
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

test "a slot first at the top level is the lead; show, keyed and switch" {
    var out = Out{};
    defer out.deinit();
    const top = try run(&out, &.{ op(SHOW, "", "", 1), el("b", 0) });
    try tt.expectEqual(@as(u32, 1), out.list.items[top].lead);
    const r = try run(&out, &.{ el("div", 3), op(SHOW, "", "", 1), el("b", 0), op(KEYED, "k", "", 0), op(TEXT_OF, "", "", 2), op(SWITCH, "", "", 3) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(u32, 0), tm.lead);
    try tt.expectEqual(@as(usize, 3), tm.slots.len);
    try tt.expectEqual(SLOT_SHOW, tm.slots[0].kind);
    try tt.expectEqual(SLOT_KEYED, tm.slots[1].kind);
    try tt.expectEqualStrings("k", tm.slots[1].key.s);
    try tt.expectEqual(SLOT_SWITCH, tm.slots[2].kind);
    try tt.expectEqual(@as(u32, 3), tm.slots[2].branch);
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

test "handler modes: quiet only when all handlers of the event are quiet with one origin" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("input", 0), op(ON_AT, "input", "", 1), op(ON_SELECT, "click", "", 2), op(ON_AT, "keydown", "", 3), op(ON, "keydown", "", 4), op(ON_AT, "blur", "", 5), op(ON_SELECT, "blur", "", 6), op(ON_UP, "change", "", 7), op(ON_SELECT, "change", "", 8) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 5), tm.handlers.len);
    try tt.expectEqual(MODE_QUIET, tm.handlers[0].mode);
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
    every.n = 2 | 8 | (5 << 4);
    var port = op(SUB, "port", "ping", 8);
    port.n = 1;
    // The mask names the paths of the label table around it: bits 0 and 2 are `a` and `c`.
    const r = try CS.compile(tt.allocator, &.{ table("a b c"), el("p", 3), every, port, op(TEXT_OF, "", "4", 1) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    try tt.expectEqual(@as(u8, 2), t.subs[0].mode);
    try tt.expectEqual(t.holes[0].deps, CS.writeMask(t.subs[0].deps));
    try tt.expectEqual(@as(u8, 1), t.subs[1].mode);
    try tt.expectEqual(compile.ALL, CS.writeMask(t.subs[1].deps));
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
    try tt.expectEqual(t.holes[1].deps, CS.writeMask(t.handlers[0].deps));
    try tt.expectEqual(@as(u32, 2), CS.readPaths());
    const r2 = try CS.compile(tt.allocator, &body, &TGATES, &out, OutS.add);
    try tt.expectEqual(compile.ALL, out.list.items[r2].holes[0].deps);
    try tt.expectEqual(compile.ALL, CS.writeMask(out.list.items[r2].handlers[0].deps));
}

test "a write wakes a read path that a template compiled after the handler brings (a switch branch, W1)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const r = try CS.compile(tt.allocator, &.{ table("x y"), el("button", 1), op(ON, "click", "1", 5), op(TEXT_OF, "", "2", 1) }, &TGATES, &out, OutS.add);
    const h = out.list.items[r].handlers[0];
    // Nothing reads `x` yet.
    try tt.expectEqual(@as(u64, 0), CS.writeMask(h.deps));
    const r2 = try CS.compile(tt.allocator, &.{ table("x"), el("i", 1), op(TEXT_OF, "", "1", 1) }, &TGATES, &out, OutS.add);
    try tt.expectEqual(out.list.items[r2].holes[0].deps, CS.writeMask(h.deps));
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
    try tt.expectEqual(theme | whole, CS.writeMask(t.handlers[0].deps));
    try tt.expectEqual(theme | whole, CS.writeMask(t.handlers[1].deps));
    try tt.expect(CS.writeMask(t.handlers[0].deps) & x == 0);
}

test "a label scope (op KEYED, n 1) makes no slot, and the sets under it are all until W2 joins them" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    var scope = op(KEYED, "settings", "", 0);
    scope.n = 1;
    const r = try CS.compile(tt.allocator, &.{ table("a"), el("div", 1), scope, el("p", 1), op(TEXT_OF, "", "1", 1) }, &TGATES, &out, OutS.add);
    const t = out.list.items[r];
    try tt.expectEqual(@as(usize, 0), t.slots.len);
    try tt.expectEqual(compile.ALL, t.holes[0].deps);
}

test "past 63 paths the read paths share the last bit, and a write of a path past them is all (W1)" {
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
    try tt.expectEqual(compile.ALL, CS.writeMask(out.list.items[r2].handlers[0].deps));
}
