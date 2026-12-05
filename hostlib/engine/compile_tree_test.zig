//! Tests of the node prototype (desktop engine) output of the shared template compiler (compile.zig), moved from platforms/dvui/host/engine/compile.zig.

const std = @import("std");
const Allocator = std.mem.Allocator;
const compile = @import("compile.zig");
const Compiler = compile.Compiler;
const EL = compile.EL;
const TEXT = compile.TEXT;
const TEXT_OF = compile.TEXT_OF;
const EACH = compile.EACH;
const SHOW = compile.SHOW;
const SUB = compile.SUB;
const EACH_SEL = compile.EACH_SEL;
const STATIC = compile.STATIC;
const ATTR = compile.ATTR;
const STYLE = compile.STYLE;
const ON = compile.ON;
const ON_AT = compile.ON_AT;
const ON_SHAPE = compile.ON_SHAPE;
const MISPLACED = compile.MISPLACED;
const HOLE_STYLE = compile.HOLE_STYLE;
const SLOT_EACH = compile.SLOT_EACH;
const SLOT_GATE = compile.SLOT_GATE;
const GATE_N = compile.GATE_N;
const MODE_SHAPE = compile.MODE_SHAPE;
const NONE = compile.NONE;
const ProtoKind = compile.ProtoKind;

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
const C = Compiler(TOp, TS, u32, tstr, .{ .output = .tree });
const EMPTY = TS{ .s = "" };

const Out = struct {
    list: std.ArrayList(C.Template) = .empty,
    fn add(ctx: *anyopaque, tm: C.Template) Allocator.Error!u32 {
        const o: *Out = @ptrCast(@alignCast(ctx));
        try o.list.append(tt.allocator, tm);
        return @intCast(o.list.items.len - 1);
    }
    fn deinit(o: *Out) void {
        for (o.list.items) |*tm| tm.deinit(tt.allocator);
        o.list.deinit(tt.allocator);
    }
};

fn el(tag: []const u8, n: u32) TOp {
    return .{ .code = EL, .a = .{ .s = tag }, .n = n };
}
fn op(code: u8, a: []const u8, b: []const u8, f: u32) TOp {
    return .{ .code = code, .a = .{ .s = a }, .b = .{ .s = b }, .text = f, .keys = f, .act = f, .branch = f };
}

fn run(out: *Out, ops: []const TOp) !u32 {
    return C.compile(tt.allocator, ops, &TGATES, &EMPTY, out, Out.add);
}

test "prototypes in pre-order; attributes in op order; a text hole is a node" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("p", 4), op(STATIC, "class", "a", 0), op(STYLE, "color", "", 5), op(ATTR, "title", "", 6), op(TEXT, "x", "", 0), op(TEXT, "", "", 0), op(TEXT_OF, "", "", 7), el("b", 0) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 4), tm.protos.len);
    try tt.expectEqual(ProtoKind.element, tm.protos[0].kind);
    try tt.expectEqual(NONE, tm.protos[0].parent);
    try tt.expectEqual(ProtoKind.text, tm.protos[1].kind);
    try tt.expectEqual(ProtoKind.hole_text, tm.protos[2].kind);
    try tt.expectEqual(@as(u32, 0), tm.protos[3].parent);
    try tt.expectEqual(@as(u32, 3), tm.protos[0].attr_len);
    try tt.expectEqual(STATIC, tm.attrs[0].code);
    try tt.expectEqual(STYLE, tm.attrs[1].code);
    try tt.expectEqual(@as(usize, 3), tm.holes.len);
    try tt.expectEqual(@as(u32, 1), tm.holes[0].attr);
    try tt.expectEqual(HOLE_STYLE, tm.holes[0].kind);
    try tt.expectEqual(@as(u32, 2), tm.holes[1].attr);
    try tt.expectEqual(@as(u32, 2), tm.holes[2].ref);
    try tt.expectEqual(NONE, tm.holes[2].attr);
    try tt.expectEqual(@as(u32, 0), tm.first);
    try tt.expectEqual(@as(u32, 0), tm.last);
}

test "a template without nodes gets one anchor" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{op(TEXT, "", "", 0)});
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 1), tm.protos.len);
    try tt.expectEqual(ProtoKind.anchor, tm.protos[0].kind);
}

test "each: an anchor slot with the item as a child template; a lead slot" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("column", 1), op(EACH, "", "", 3), el("row", 1), op(TEXT_OF, "", "", 4) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 2), out.list.items.len);
    try tt.expectEqual(ProtoKind.anchor, tm.protos[1].kind);
    try tt.expectEqual(@as(u32, 1), tm.slots[0].ref);
    try tt.expectEqual(@as(u32, 0), tm.slots[0].child);
    try tt.expectEqual(@as(u32, 0), tm.lead);
    const top = try run(&out, &.{ op(SHOW, "", "", 1), el("b", 0) });
    try tt.expectEqual(@as(u32, 1), out.list.items[top].lead);
}

test "subscriptions are zero-size nodes; handlers of one event are one handler" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("text_input", 1), op(ON_AT, "input", "", 1), op(ON, "keydown", "", 2), op(ON_SHAPE, "submit", "", 3), op(ON, "keydown", "", 4), op(SUB, "task", "load k", 9) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 2), tm.protos.len);
    try tt.expectEqual(ProtoKind.sub, tm.protos[1].kind);
    try tt.expectEqual(@as(u32, 1), tm.subs[0].ref);
    try tt.expectEqualStrings("load k", tm.subs[0].arg.s);
    try tt.expectEqual(@as(usize, 3), tm.handlers.len);
    try tt.expectEqual(@as(u8, 0), tm.handlers[0].mode);
    try tt.expectEqualSlices(u32, &.{ 2, 4 }, tm.acts[tm.handlers[1].off..][0..tm.handlers[1].len]);
    try tt.expectEqual(MODE_SHAPE, tm.handlers[2].mode);
    try tt.expectEqual(@as(u32, 0), tm.protos[0].attr_len);
}

test "a gate before an each makes it a gated each slot; before another node, a gated part" {
    var out = Out{};
    defer out.deinit();
    var gate = op(EACH_SEL, "", "", 0);
    gate.n = GATE_N;
    var gate2 = gate;
    gate2.n = GATE_N + 1;
    const r = try run(&out, &.{ el("column", 3), gate, op(EACH, "", "", 3), el("row", 0), gate2, el("p", 1), op(TEXT_OF, "", "", 4), op(EACH, "", "", 5), el("b", 0) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 3), tm.slots.len);
    try tt.expectEqual(SLOT_EACH, tm.slots[0].kind);
    try tt.expect(tm.slots[0].gated);
    try tt.expectEqual(@as(u32, 70), tm.slots[0].diff);
    try tt.expectEqual(@as(u32, 3), tm.slots[0].keys);
    try tt.expectEqual(SLOT_GATE, tm.slots[1].kind);
    try tt.expect(tm.slots[1].gated);
    try tt.expectEqual(@as(u32, 71), tm.slots[1].diff);
    try tt.expectEqual(@as(usize, 1), out.list.items[tm.slots[1].child].holes.len);
    try tt.expectEqual(SLOT_EACH, tm.slots[2].kind);
    try tt.expect(!tm.slots[2].gated);
    // Anchors: the column, then one anchor for each slot.
    try tt.expectEqual(@as(usize, 4), tm.protos.len);
}

var t_misplaced: [64]u8 = undefined;
var t_misplaced_len: usize = 0;
fn tMisplaced(event: []const u8, what: []const u8) void {
    const s = std.fmt.bufPrint(&t_misplaced, "{s} {s}", .{ what, event }) catch unreachable;
    t_misplaced_len = s.len;
}

test "an item action outside its list is no attribute; the host hook is told" {
    var out = Out{};
    defer out.deinit();
    compile.misplaced = &tMisplaced;
    defer compile.misplaced = null;
    const r = try run(&out, &.{ el("button", 0), op(MISPLACED, "click", "remove_if", 0), op(ON, "click", "", 2) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("remove_if click", t_misplaced[0..t_misplaced_len]);
    try tt.expectEqual(@as(u32, 0), tm.protos[0].attr_len);
    try tt.expectEqual(@as(usize, 1), tm.handlers.len);
}

test "animation bits: static data-boink-* attributes of the template's own elements (E8a)" {
    var out = Out{};
    defer out.deinit();
    const in = try run(&out, &.{ el("label", 0), op(STATIC, "data-boink-in", "tween duration=400 delay=0 easing=linear frames=0%25{alpha:0}", 0) });
    try tt.expectEqual(compile.ANIM_IN, out.list.items[in].anim);
    const global = try run(&out, &.{ el("label", 0), op(STATIC, "class", "a", 0), op(STATIC, "data-boink-in", "x global", 0) });
    try tt.expectEqual(compile.ANIM_IN | compile.ANIM_GLOBAL_IN, out.list.items[global].anim);
    // A nested element marks its template; an each item marks the item template only.
    const r = try run(&out, &.{ el("column", 2), el("row", 0), op(STATIC, "data-boink-t", "x", 0), op(EACH, "", "", 3), el("row", 0), op(STATIC, "data-boink-animate", "flip", 0) });
    const tm = out.list.items[r];
    try tt.expectEqual(compile.ANIM_IN | compile.ANIM_OUT, tm.anim);
    try tt.expectEqual(compile.ANIM_FLIP, out.list.items[tm.slots[0].child].anim);
    // Other attributes: no bits.
    const plain = try run(&out, &.{ el("label", 0), op(STATIC, "data-boink-tx", "x", 0), op(ATTR, "title", "", 1) });
    try tt.expectEqual(@as(u8, 0), out.list.items[plain].anim);
}

test "animation bits: an attribute hole with a data-boink-* name (E8a)" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("label", 0), op(ATTR, "data-boink-out", "", 1), op(STYLE, "data-boink-in", "", 2) });
    // A style hole is not an attribute: only the attribute hole marks.
    try tt.expectEqual(compile.ANIM_OUT, out.list.items[r].anim);
}

const CS = Compiler(TOp, TS, u32, tstr, .{ .output = .tree, .sets = true });

const OutS = struct {
    list: std.ArrayList(CS.Template) = .empty,
    fn add(ctx: *anyopaque, tm: CS.Template) Allocator.Error!u32 {
        const o: *OutS = @ptrCast(@alignCast(ctx));
        try o.list.append(tt.allocator, tm);
        return @intCast(o.list.items.len - 1);
    }
    fn deinit(o: *OutS) void {
        for (o.list.items) |*tm| tm.deinit(tt.allocator);
        o.list.deinit(tt.allocator);
    }
};

/// An index mark (IX1): a label scope, `n` 1, whose token 0 is `#`.
fn ixMark(labels: []const u8) TOp {
    return .{ .code = compile.KEYED, .n = compile.LABEL_SCOPE, .a = .{ .s = labels } };
}

test "tree: an index mark sets `ix` and the read bit of its path; a stored mark after it stays; an inner each has its own (IX1)" {
    // <column> [# /rows#] [=] {#each 2 rows} <row> {1 rows#} [# ^] {#each 3 rows.tags} <p>{4 rows#}</p> {/each} </row> {/each} </column>
    const ops = [_]TOp{ el("column", 1), ixMark("# /rows#"), ixMark("="), op(EACH, "", "/rows", 2), el("row", 2), op(TEXT_OF, "", "/rows#", 1), ixMark("# ^"), op(EACH, "", "/rows.tags", 3), el("p", 1), op(TEXT_OF, "", "/rows#", 4) };
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const r = try CS.compile(tt.allocator, &ops, &TGATES, &EMPTY, &out, OutS.add);
    const outer = out.list.items[r].slots[0];
    try tt.expectEqual(compile.IX_SELF, outer.ix);
    try tt.expect(outer.stored);
    const item = out.list.items[outer.child];
    try tt.expectEqual(item.holes[0].deps, outer.ixDeps());
    try tt.expect(outer.ixDeps() != compile.ALL and outer.ixDeps() & outer.keys_deps == 0);
    try tt.expectEqual(compile.IX_OUTER, item.slots[0].ix);
    try tt.expectEqual(compile.IX_ALL, item.slots[0].ix_bit);
    // Without sets: the bits, no read set.
    var outn = Out{};
    defer outn.deinit();
    const rn = try run(&outn, &ops);
    try tt.expectEqual(compile.IX_SELF, outn.list.items[rn].slots[0].ix);
    try tt.expectEqual(compile.IX_OUTER, outn.list.items[outn.list.items[rn].slots[0].child].slots[0].ix);
}

/// A write base or a slot mark (op KEYED, `n` 0) with its text.
fn mark(a: []const u8) TOp {
    return .{ .code = compile.KEYED, .n = 0, .a = .{ .s = a } };
}

test "tree: slot content finds the nearest frame of its owner, as in HTML: Mid's content reads Mid's state, P's forwarded content P's (JF7)" {
    var out = OutS{};
    defer out.deinit();
    defer CS.freePaths(tt.allocator);
    const r0 = try CS.compile(tt.allocator, &.{ el("i", 2), op(TEXT_OF, "", "p.k", 1), op(TEXT_OF, "", "p.md.mv", 2) }, &TGATES, &EMPTY, &out, OutS.add);
    const pk = out.list.items[r0].holes[0].deps;
    const pmdmv = out.list.items[r0].holes[1].deps;
    const r = try CS.compile(tt.allocator, &.{ mark("\x01name p"), mark("\x02/p"), mark("\x02md\x00P"), mark("\x02c\x00Mid"), el("column", 2), mark("\x03Mid"), el("u", 1), op(TEXT_OF, "", "mv", 1), mark("\x03P"), el("b", 1), op(ON, "click k", "", 5), op(TEXT_OF, "", "k", 2) }, &TGATES, &EMPTY, &out, OutS.add);
    const t = out.list.items[r];
    try tt.expectEqual(pmdmv, t.holes[0].deps);
    try tt.expectEqual(pk, t.holes[1].deps);
    try tt.expectEqual(pk, CS.writeMask(t.handlers[0].deps) & (pk | pmdmv));
}
