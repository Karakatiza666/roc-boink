//! Template compiler shared by the block host (platforms/web, the web) and the
//! desktop engine (platforms/dvui; docs/BOINK_SIGNALS.md 8.2,
//! docs/gpu/DESIGN.md 6.10). It reads the flat ops of packages/core/Template.roc one
//! time and gives templates: node refs, holes, handlers, slots and subscriptions. The
//! op codes, slots, holes, handler grouping, modes and gates are the same for both;
//! the output is chosen at compile time (`Options.output`), so neither host carries
//! the other's code:
//!
//! `.html` (the web): an HTML string and node paths. `refs` are node paths from the
//! top of the fragment, as words: the path length, then the steps. `first` and `last`
//! are the refs of the first and last top-level nodes. `lead` is 1 + the slot whose
//! anchor is the first top-level node, or 0. The HTML matches the static backend
//! (packages/core/View.roc). Adjacent static texts are one DOM node; the children of a
//! void tag are skipped; style holes of an element go last (one `style` group).
//!
//! `.tree` (the desktop): **node prototypes** for a retained tree.
//! - Every node of a template is a prototype, numbered in pre-order. A node's ref is
//!   its prototype index, so a block's nodes are `base + 0 .. base + protos.len`.
//! - Kinds: an element (its tag, its attributes in op order), static text, a text
//!   hole (a text node whose text is a cell), an anchor (a slot: `each`, `show`,
//!   `switch`; its children go before it) and a subscription (zero size;
//!   kind `"task"` is a task node). Subscriptions are nodes here, so task nodes have
//!   a place in document order (`TestHost.tasks`).
//! - Attributes stay in op order with their kind (static, or a hole kind), so the
//!   canonical dump prints them as `View.open_tag` does. A hole knows its attribute
//!   index. No style group: each style hole is its own attribute.
//! - Static texts are not joined and the children of an HTML void tag are kept: the
//!   tree is not parsed HTML, and `View.render` prints both that way.
//! - An item action outside its list (MISPLACED) is told to `misplaced`.
//!
//! Both: a template always has at least one top-level node (an empty one gets an anchor).

const std = @import("std");
const Allocator = std.mem.Allocator;
const names = @import("names.zig");

// Op codes, as in Template.roc.
pub const EL: u8 = 1;
pub const TEXT: u8 = 2;
pub const TEXT_OF: u8 = 3;
pub const EACH: u8 = 4;
pub const SHOW: u8 = 5;
pub const SWITCH: u8 = 6;
pub const KEYED: u8 = 7;
pub const SUB: u8 = 8;
pub const EACH_SEL: u8 = 9;
pub const STATIC: u8 = 10;
pub const ATTR: u8 = 11;
pub const PROP: u8 = 12;
pub const BOOL: u8 = 13;
pub const STYLE: u8 = 14;
/// A derived value (docs/BOINK_CONSOLIDATE.md 11.2, step K1): its `branch` gives its table
/// (`[]` when the value did not change, else op 16, the next derive, then the readers).
/// A node (an anchor and a slot of kind DERIVE, no child op). `n` 1 (boink): before any
/// other slot op of its template, so slot k is derive k; `b` is its read set, `a` its place
/// (a write set); its readers are ops of its template and the templates under it with a
/// reader mark (READER_SHIFT). `n` 1 + DERIVE_NEW: the same, with no equality cut-off (IT2).
/// `n` 0 (`View.computed`, step K2): a slot like any other, after the derives of `n` 1; `b`
/// its read set (the scope's); the ops of its table after op 0 are its child, which the
/// engine compiles at run time (`DERIVE_PLACE`) and mounts at the anchor.
pub const DERIVE: u8 = 16;
/// A derive (`n` 1) with no equality cut-off (IT2, an iterated `{#each}`): each run gives a
/// new table, and op 0 of a table is no next derive (the check host calls it, and it gives
/// `[]`). The engine calls the derive's own function (or its reader's) at mount and at each
/// refresh whose write meets its read set.
pub const DERIVE_NEW: u32 = 2;
/// The place of the child of a derive with `n` 0: the read path of a hole of the child
/// that names no labels (it reads the value only). No handler writes it; the engine wakes
/// the holes of the child when the value changes (a write of all wakes them too).
pub const DERIVE_PLACE = "\x02";
/// A hole or `show` op of the child of a derive with `n` 0 whose function the engine takes
/// from the same op of the derive's current table. The engine sets this `n` on the ops of
/// the table it compiles the child from (the child of a later table with the same shape
/// keeps the nodes and calls the new functions).
pub const CHILD_READER: u32 = 0xFFFF_FFFF;
/// The reader mark of an op (IT2) is the high half of its `n` (`n >> READER_SHIFT`; 0: none),
/// on any op kind, so the low half keeps the op's own flags (`OWN_N`). Bits 0 to 7: the reader,
/// the op of the derive's table whose function the engine calls in place of the op's own
/// (`text` for a hole, a `show` flag, the key of a switch or an await and the selected key of
/// an each; `keys` for the keys of an each; `branch` for a derive). Bits 8 to 11: the derive + 1
/// (at most 15 derives in a template). Bits 12 to 15: the level, the number of blocks with
/// derives to pass, from the op's block up, before the block whose derive it reads (an inner
/// list's item reads the outer item past the block that holds the inner derive). The engine
/// reads the mark from the op (through the `name` of a hole and the `key` of a slot, which
/// point into the op), so `Hole` and `Slot` do not grow (a larger `Hole` costs about 400 B of
/// wasm). CHILD_READER is no mark: no generator gives an op the low half 0xFFFF.
pub const READER_SHIFT = 16;
/// The low half of `n`: the op's own flags.
pub const OWN_N: u32 = 0xFFFF;
/// An await block (docs/BOINK_TASK_WRITES.md 4.3, step AW2): `text` its key hole, `act` the
/// start of its task, and one child op, its pending part. A node (an anchor and a slot of kind
/// AWAIT, whose `branch` is the op's `act`). The engine mounts the pending part and calls the
/// start with the pending part's block and the key; the task's end hands the host the table
/// of the settled part (op 0 its render closure, then the part), which the engine compiles at
/// run time and mounts in place of the pending part (`Engine.settle`).
pub const AWAIT: u8 = 17;
/// A delayed await (`delay={ms}`, `View.await_delayed`, RT14): its key hole gives
/// DELAY_MARK, the delay in ms as a decimal number, DELAY_MARK, then the key. A host with
/// the delayed await (`Engine` DELAY) reads the delay at each start and compares only the
/// key; any other host reads the whole text as the key, so the await works without delay.
pub const DELAY_MARK: u8 = 4;
/// A lazy each (WN, `View.EachBy` kind 3): `keys` its keys hole, `text` its header hole, and
/// one child op, the carrier of its part: an EL that is no element, `a` its options
/// ("<initial> <overscan> <stripe> <flags>"), `n` 2 when a SUB of kind "range" (its range
/// handler, a subscription of the template the lazy each is in) comes before its item, else
/// 1. A node: an anchor and a slot of kind SLOT_LAZY, on a host with `Options.lazy` only
/// (any other host carries none of its code, 0 B; boink gives it no lazy each).
pub const LAZY: u8 = 18;
/// An item action outside its list (`remove_if`, `on_list`, `on_select` outside an
/// `each`/`each_sel`, from `Template.lower_checked`): `a` the event, `b` the function. It does nothing; the
/// compilers tell `misplaced` (set by the host) one time per op: the tree compiler in every
/// build, the HTML compiler when the host asks (`Options.misplaced`; the web has no such op).
/// The web's HTML compiler reads op 15 as a media hole (HOLE_MEDIA: `text` its value, `a` the
/// bind's name), which boink makes for the binds of `<audio>` and `<video>`.
pub const MISPLACED: u8 = 15;

/// The nesting cap of elements (D11): the depth cap of the Blink HTML parser. A deeper element is left out.
pub const MAX_DEPTH: u32 = 512;

/// Called for each MISPLACED op: the event and the function name.
pub var misplaced: ?*const fn (event: []const u8, what: []const u8) void = null;

/// Told, in a debug engine, what the HTML output leaves out: a name (names.zig: `what` says of
/// which, `value` is ""), or a style declaration (its name and value). The check host prints a line.
pub var refused: ?*const fn (what: []const u8, name: []const u8, value: []const u8) void = null;
pub const ON: u8 = 20;
pub const ON_UP: u8 = 21;
pub const ON_AT: u8 = 22;
pub const ON_SELECT: u8 = 23;
pub const ON_SHAPE: u8 = 24;

// Hole kinds and slot kinds.
pub const HOLE_TEXT: u8 = 0;
pub const HOLE_ATTR: u8 = 1;
pub const HOLE_PROP: u8 = 2;
pub const HOLE_BOOL: u8 = 3;
pub const HOLE_STYLE: u8 = 4;
/// A media hole (web-apis 3.4, op 15 on the web: `bind:paused` and the other binds of `<audio>`
/// and `<video>`). Its text goes to the host's media code, not to an attribute.
pub const HOLE_MEDIA: u8 = 5;
pub const SLOT_EACH: u8 = 0;
pub const SLOT_SHOW: u8 = 1;
pub const SLOT_SWITCH: u8 = 2;
pub const SLOT_EACH_SEL: u8 = 4;
/// An `each_with`: op EACH_SEL with `n` 1. The engine does not call its `text`; a write that reaches it refreshes all items.
pub const SLOT_EACH_DEPS: u8 = 5;
/// A gated part (`Lift.focus_eq`): op EACH_SEL with `n` 2 + its gate number before a node that is not an
/// `each`. One child block, refreshed after a full write only when `diff` says the part
/// changed. A gate before an `each` is not a slot of its own: it makes that each slot
/// `gated` with the gate's `diff` (`Lift.each_eq`).
pub const SLOT_GATE: u8 = 6;
/// A lazy each (op LAZY, `Options.lazy`): `text` its header hole, `key` its options (the `a`
/// of its carrier).
pub const SLOT_LAZY: u8 = 7;
/// The least `n` of an EACH_SEL op that is a gate (`n` - GATE_N is its number in `gates`).
pub const GATE_N: u32 = 2;

/// `Slot.ix` (docs/BOINK_WRITES.md 3.3, IX1): the bits of an index mark, a label scope
/// before an each (and before its stored mark) whose token 0 is `#` (`# /rows#`, `# ^`,
/// `# /rows.tags# ^`). IX_SELF: a label names the index read path of the each (`rows#`,
/// read at any depth of its items; `/` alone: all), whose read bit is `Slot.ixDeps`.
/// IX_OUTER (`^`): its items read the index of an each around it. No path starts with `#`,
/// so a mark never clashes with a label; a hand-written L3 view makes none.
pub const IX_SELF: u8 = 1;
pub const IX_OUTER: u8 = 2;
/// `Slot.ix_bit` of an index path that reads all.
pub const IX_ALL: u8 = 0xFF;

// Handler modes (docs/BOINK_SIGNALS.md, 4.6). UP: the origin is
// the scope of the list around the item. QUIET, only with UP (`on_select`, the
// select mode): the write is the selection and changes no list an `each` shows, so
// the refresh skips the items that are not the old or the new selected item. Without
// UP the bit is cleared (`selectMode`; the quiet hint is gone, W7 and C4c).
// SHAPE: the write changes no item that stays in a list, so the refresh
// reconciles the lists and skips the kept items that are not on the origin path.
/// `sideSets` for a handler: no each op.
const NONE_AT: usize = std.math.maxInt(usize) - 1;
pub const MODE_UP: u8 = 1;
pub const MODE_QUIET: u8 = 2;
pub const MODE_SHAPE: u8 = 4;
/// The `n` bits of a handler op with a modifier (JF4): `|prevent` (Roc mode bit 32) and
/// `|stop` (mode bit 64). The engine ORs them over the acts of one event (`Handler`).
pub const PREVENT_N: u32 = 4;
pub const STOP_N: u32 = 8;
/// The `n` bits of a pointer handler (EV1): `|capture` (Roc mode bit 128), a handler that reads the
/// samples of a move (mode bit 256) and `|lock` (mode bit 512).
pub const CAPTURE_N: u32 = 16;
pub const SAMPLES_N: u32 = 32;
pub const LOCK_N: u32 = 64;
/// `|outside` of a press or click handler (Roc mode bit 1024).
pub const OUTSIDE_N: u32 = 128;
/// The wire of the modifiers: the top bits of the handler word of a host's ON op
/// (`Handler.wire`): 31 `|stop`, 30 `|prevent`, and for a host with `Options.pointer` (the web,
/// Blitz; EV2, EV3) 29 `|capture`, 28 a samples reader, 27 `|lock`, 26 `|outside`. No engine has 2^26 handlers
/// in a template, so the index keeps its bits (`WIRE_INDEX`).
pub const WIRE_PREVENT: u32 = 1 << 30;
pub const WIRE_STOP: u32 = 1 << 31;
pub const WIRE_CAPTURE: u32 = 1 << 29;
pub const WIRE_SAMPLES: u32 = 1 << 28;
pub const WIRE_LOCK: u32 = 1 << 27;
pub const WIRE_OUTSIDE: u32 = 1 << 26;
pub const WIRE_INDEX: u32 = WIRE_OUTSIDE - 1;

pub const NONE: u32 = 0xFFFF_FFFF;

/// Animation bits of a template (docs/ANIMATION_DESIGN.md 4.1; both outputs), from the static
/// attributes of its own elements (not of its parts and items): `data-boink-t` (intro and
/// outro), `data-boink-in`, `data-boink-out`, `data-boink-animate`, and attribute holes
/// with these names. A static spec whose last token is `global` sets the global bit of its
/// side too: it plays also when a block around its block mounts or goes.
pub const ANIM_IN: u8 = 1;
pub const ANIM_OUT: u8 = 2;
pub const ANIM_GLOBAL_IN: u8 = 4;
pub const ANIM_GLOBAL_OUT: u8 = 8;
pub const ANIM_FLIP: u8 = 16;

/// The animation bits of attribute `name` with static value `value` (null: a hole). A spec
/// is global when its last token is `global` (`Anim` puts it last). Plain loops and no
/// `std.mem.eql`: a small web host.
pub noinline fn animBits(name: []const u8, value: ?[]const u8) u8 {
    const sides = [_][]const u8{ "data-boink-t", "data-boink-in", "data-boink-out", "data-boink-animate" };
    const all = [_]u8{ ANIM_IN | ANIM_OUT, ANIM_IN, ANIM_OUT, ANIM_FLIP };
    for (sides, all) |side, bits| {
        if (!sameStr(name, side)) continue;
        const v = value orelse return bits;
        const g = v.len >= 6 and sameUpTo(v[v.len - 6 ..], "global") and (v.len == 6 or v[v.len - 7] == ' ');
        return if (g) bits | (bits & (ANIM_IN | ANIM_OUT)) << 2 else bits;
    }
    return 0;
}

/// Read and write sets (docs/TEMPLATES_DESIGN.md 5.11, docs/BOINK_WRITES.md 3.1). The
/// `b` of a hole, each, switch or handler op is a list of tokens split by a space, one
/// for each set (an `each`: its keys, then its watched hole). A token that starts with a
/// digit is a mask over the label table around the op (op KEYED with `n` LABEL_TABLE:
/// `a` names the mask bits in bit order); any other token is a name. A name is a path of
/// the model (`todos`, `settings.theme`). An empty or missing token is ALL, and so is a
/// mask with no table around it. The host interns the paths of the app: each read path
/// gets a bit (`Deps` of a hole or slot), and a write is the set of paths it writes (a
/// set id, `Compiler.writeSet`), whose read bits come from the paths they overlap
/// (`Compiler.writeMask`).
///
/// Writer tokens (docs/BOINK_TASK_WRITES.md 3.3, step X2b): among a handler's labels,
/// or leading the `b` of a task node (op SUB of kind "task", before its "name key"), a
/// token `>path` names writer `k` of the tasks it starts (`k` from 0, in token order; a
/// handler's from the first act of its event, which all its acts share); `>a+b` is a
/// group, one set of both paths; `>/` the
/// root (all). Their write sets are made when the template compiles. A handler or node
/// with writer tokens gives its tasks a writer list (`Compiler.writerSet`) and the empty
/// own set: its node start, its task's end reply and a write with no writer wake nothing.
pub const ALL: u64 = 0xFFFF_FFFF_FFFF_FFFF;

/// Op KEYED with this `n`: a label table (`a`: the names of the mask bits of the ops
/// under it). One child; no node and no slot. A write base under it ends it (`BASE_MARK`).
/// A mask with no table around it reads all (EM1; a DEBUG engine reports it).
pub const LABEL_TABLE: u32 = 2;

/// Op KEYED with this `n`: a label scope (`a`: its labels, split by a space). The same as
/// op KEYED with `n` 0 whose `a` starts with byte LABEL_MARK (`Lift.scope`, so a view
/// needs no code of its own for it). One child; no node and no slot; the sets under it
/// are relative to its labels.
pub const LABEL_SCOPE: u32 = 1;
pub const LABEL_MARK: u8 = 1;

/// An op that is a label scope: KEYED with `n` LABEL_SCOPE, or `n` 0 whose `a` starts with LABEL_MARK.
pub fn isLabelScope(code: u8, n: u32, a: []const u8) bool {
    return code == KEYED and (n == LABEL_SCOPE or (n == 0 and a.len > 0 and a[0] == LABEL_MARK));
}

/// Op KEYED with `n` 0 whose `a` starts with this byte: a write base (AW14 D2; `a` after the
/// byte: its paths, split by a space). One child; no node and no slot. Under it the relative
/// tokens of a handler's write labels (`click n`) join to the base, not to the label scope:
/// a component's handlers name the paths of its own state, and its use gives the base
/// (`/rows[].c`). A relative base joins to the base around it (a component in a component),
/// else to the label scope. The base crosses into the templates the engine compiles on its
/// own with the label scope (LC1). The label table around it does not (EM1): a base is
/// where a component's ops start in its parent's op list (op 100 splices them right
/// after it), and the parent's table does not name the component's mask bits; the
/// component's own table, its first op, does. A named base (CB1) has a token `name:path` for
/// each bindable prop of the component (`\x02value:/draft touched:/rows[].seen`): a relative
/// name joins only to the path of the token whose name is its first segment (`touched.at` is
/// `rows[].seen.at`), and to every path when no token has that name (wide, never wrong).
pub const BASE_MARK: u8 = 2;

/// Op KEYED with `n` 0 whose `a` starts with this byte: slot content (JF7; `a` after the byte:
/// the id of the template that wrote it, its owner). One child; no node and no slot. Content
/// is written in its owner's scope but mounted in a component's tree, so its child compiles in
/// the label scope and write base of the nearest frame with that id around it: the state where
/// its owner's use of the component starts. A write base with an id (`a` = paths, a 0 byte, the
/// id) keeps that frame; with an id and no paths it keeps the base around it (a use of the whole
/// state). The frames cross into the templates the engine compiles on its own (LC1 `context`).
/// No frame: its sets are all (wide, never stale).
pub const SLOT_MARK: u8 = 3;

/// The event of a handler op's `a`: the text before the first space (its write labels follow).
pub fn eventOf(a: []const u8) []const u8 {
    for (a, 0..) |ch, at| if (ch == ' ') return a[0..at];
    return a;
}

/// Token `k` of `b` (split by a space), or "". A plain loop: `std.mem.splitScalar`
/// costs 1.1 KB of wasm.
pub fn tokenOf(b: []const u8, k: usize) []const u8 {
    var n: usize = 0;
    var start: usize = 0;
    for (b, 0..) |ch, at| if (ch == ' ') {
        if (n == k) return b[start..at];
        n += 1;
        start = at + 1;
    };
    return if (n == k) b[start..] else "";
}

/// Bytes `x` and `y` are equal (one body for every such check: small in wasm).
pub fn sameStr(x: []const u8, y: []const u8) bool {
    return x.len == y.len and sameUpTo(x, y);
}

/// Bytes `x` and `y` are equal for `y.len` bytes (a plain loop, small in wasm).
pub fn sameUpTo(x: []const u8, y: []const u8) bool {
    if (x.len < y.len) return false;
    for (y, 0..) |ch, at| if (x[at] != ch) return false;
    return true;
}

/// The first place of byte `ch` in `s`. A plain loop: `std.mem.indexOfScalar` is vector
/// code, about 1 KB of wasm (W6).
fn byteAt(s: []const u8, ch: u8) ?usize {
    for (s, 0..) |x, at| if (x == ch) return at;
    return null;
}

/// Two paths overlap when they are equal or one is a prefix of the other at a dot. An
/// item segment `[]` (`rows[].n`, W6) is left out: as a place, `rows[].n` is `rows.n`.
pub fn overlaps(x: []const u8, y: []const u8) bool {
    return relate(x, y) != 0;
}

/// Paths `x` and `y` with their item segments skipped: 0 they differ, 1 they are equal,
/// 2 one is a prefix of the other at a dot. In place, no copy.
fn relate(x: []const u8, y: []const u8) u8 {
    var i: usize = 0;
    var j: usize = 0;
    while (true) : ({
        i += 1;
        j += 1;
    }) {
        i = pastItems(x, i);
        j = pastItems(y, j);
        if (i == x.len or j == y.len) break;
        if (x[i] != y[j]) return 0;
    }
    if (i == x.len and j == y.len) return 1;
    return if ((if (i == x.len) y[j] else x[i]) == '.') 2 else 0;
}

/// The first place at or after `at` in `p` that is not an item segment `[]`.
fn pastItems(p: []const u8, at: usize) usize {
    var k = at;
    while (k + 1 < p.len and p[k] == '[' and p[k + 1] == ']') k += 2;
    return k;
}

/// W6: write path `w` keeps the structure (length, order, keys) of each list it names
/// before an item segment: `rows[].n` keeps `rows`, `rows[].tags[].x` keeps `rows` and
/// `rows.tags`. True when read path `r` is one of them. A stored each whose keys read `r`
/// is then not woken by `w`, at any item depth (W7: the promise has no depth).
pub fn keepsList(w: []const u8, r: []const u8) bool {
    var k: usize = 0;
    while (k + 1 < w.len) : (k += 1) {
        if (w[k] == '[' and w[k + 1] == ']' and relate(w[0..k], r) == 1) return true;
    }
    return false;
}

/// Path `p` has an item segment.
pub fn hasItem(p: []const u8) bool {
    return byteAt(p, '[') != null;
}

/// Path `name` is one of the labels of `scope` or a path under one (at a dot): under that
/// scope it names that label, not a path joined to it (`scope("todos filter", scope("todos", ...))`).
fn inScope(scope: []const u8, name: []const u8) bool {
    var k: usize = 0;
    while (true) : (k += 1) {
        const t = tokenOf(scope, k);
        if (t.len == 0) return false;
        if (sameUpTo(name, t) and (name.len == t.len or name[t.len] == '.' or name[t.len] == '[')) return true;
    }
}

/// The path of token `t` of a write base: after its `:` in a named base (CB1: `name:path`,
/// the place of a component's bindable prop `name`), else all of `t`.
fn basePath(t: []const u8) []const u8 {
    return if (byteAt(t, ':')) |k| t[k + 1 ..] else t;
}

/// The first segment of a relative name: up to its first `.` or `[` (`tally` of `tally.count`).
fn firstSeg(name: []const u8) []const u8 {
    for (name, 0..) |ch, at| if (ch == '.' or ch == '[') return name[0..at];
    return name;
}

/// Token `t` of a named base is the one of relative name `name`: its name, before the `:`,
/// is the whole first segment of `name` (`tally` takes `tally.count`, `tallyX` does not).
fn nameIs(t: []const u8, name: []const u8) bool {
    const k = byteAt(t, ':') orelse return false;
    return std.mem.eql(u8, t[0..k], firstSeg(name));
}

/// Some token of `sc` is the one of `name` (`nameIs`): then `name` joins to those tokens only.
fn hasName(sc: []const u8, name: []const u8) bool {
    var k: usize = 0;
    while (tokenOf(sc, k).len > 0) : (k += 1) if (nameIs(tokenOf(sc, k), name)) return true;
    return false;
}

/// Field `k` of the sets in `b`, or ALL.
pub noinline fn depsOf(b: []const u8, k: usize) u64 {
    // One pass, no std.fmt.parseInt: its overflow check needs __multi3, which the wasm hosts do not link.
    var n: usize = 0;
    var v: u64 = 0;
    var digits = false;
    for (b) |ch| {
        if (ch == ' ') {
            if (n == k) break;
            n += 1;
            v = 0;
            digits = false;
        } else if (ch < '0' or ch > '9' or v > (ALL - 9) / 10) {
            return ALL;
        } else {
            v = v * 10 + (ch - '0');
            digits = true;
        }
    }
    return if (n == k and digits) v else ALL;
}

/// `.tree` output: the kind of a node prototype.
pub const ProtoKind = enum(u8) { element, text, hole_text, anchor, sub };

/// What a sink gets for a template (`Sink.template`, `.tree` output): its prototypes
/// without the Roc types. Slices borrow the template ops, which live for the whole run.
pub const AttrDesc = struct { code: u8, name: []const u8, value: []const u8 };
pub const ProtoDesc = struct { kind: ProtoKind, parent: u32, name: []const u8, arg: []const u8, attrs: []const AttrDesc };

// The mode of one handler op: the code minus 20 (codes 20 to 27).
fn modeOf(code: u8) u8 {
    return code - ON;
}

/// The hole kind of an attribute op. Op 15 is a media hole where `media` (the web, whose apps
/// carry no MISPLACED op), else MISPLACED, which is no hole.
fn holeKind(code: u8, media: bool) ?u8 {
    return switch (code) {
        ATTR => HOLE_ATTR,
        PROP => HOLE_PROP,
        BOOL => HOLE_BOOL,
        STYLE => HOLE_STYLE,
        MISPLACED => if (media) HOLE_MEDIA else null,
        else => null,
    };
}

const ANCHOR = "<!---->";

const VOID = [_][]const u8{ "area", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr" };

/// The namespace of an element, as every host makes it (`runtime.js` `childNs`, the Blitz
/// reader's `Ns`, `View.render`).
pub const Ns = enum(u8) { html, svg, math };

/// The namespace of an element `tag` in a place of namespace `place`: `svg` is SVG, `math` MathML.
pub fn nsOf(tag: []const u8, place: Ns) Ns {
    if (std.mem.eql(u8, tag, "svg")) return .svg;
    if (std.mem.eql(u8, tag, "math")) return .math;
    return place;
}

/// The namespace of the children of an element `tag` of namespace `ns`: HTML again in SVG's
/// `foreignObject`, `desc` and `title` and in MathML's `mi`, `mo`, `mn`, `ms` and `mtext`.
pub fn kidsNs(ns: Ns, tag: []const u8) Ns {
    const again: []const []const u8 = switch (ns) {
        .html => return .html,
        .svg => &.{ "foreignObject", "desc", "title" },
        .math => &.{ "mi", "mo", "mn", "ms", "mtext" },
    };
    for (again) |t| if (std.mem.eql(u8, t, tag)) return .html;
    return ns;
}

/// A raw text element of HTML: the parser reads its text with no character references, up
/// to its end tag. `style` and `script` by the ASCII-lowercased name, in HTML only (SVG and
/// MathML `style` and `script` have escaped text). `View.render`, `runtime.js` `build` and
/// the Blitz reader (`is_raw`) agree.
pub const Raw = enum(u8) { none, style, script };

pub fn rawOf(ns: Ns, tag: []const u8) Raw {
    if (ns != .html) return .none;
    if (std.ascii.eqlIgnoreCase(tag, "style")) return .style;
    if (std.ascii.eqlIgnoreCase(tag, "script")) return .script;
    return .none;
}

/// A void element: no children, no end tag. By the ASCII-lowercased name, in HTML only.
pub fn isVoid(ns: Ns, tag: []const u8) bool {
    if (ns != .html) return false;
    for (VOID) |v| if (std.ascii.eqlIgnoreCase(v, tag)) return true;
    return false;
}

/// Whether raw text `text` would end its element `raw`, or in a `script` start a comment that
/// hides the end tag: `</` and the element's name in any case, or `<!--` in a `script`. Such a
/// text is not written (`View.ends_raw`).
pub fn endsRaw(raw: Raw, text: []const u8) bool {
    return switch (raw) {
        .none => false,
        .style => holds(text, "</style"),
        .script => holds(text, "</script") or holds(text, "<!--"),
    };
}

/// Whether `text` holds `part`, in any ASCII case.
fn holds(text: []const u8, part: []const u8) bool {
    var i: usize = 0;
    while (i + part.len <= text.len) : (i += 1) if (std.ascii.eqlIgnoreCase(text[i..][0..part.len], part)) return true;
    return false;
}

pub const Output = enum { html, tree };

pub const Options = struct {
    output: Output,
    /// false (the web hosts without the gate engine): a gate op is skipped and its child
    /// compiles in its place, so a gated each or part refreshes as an ungated one (a
    /// gate only ever skips refreshes, so this is the same page). `gates` is ignored then.
    gates: bool = true,
    /// Read the read and write sets in `b` (5.11). false: every hole and handler has ALL.
    sets: bool = false,
    /// Count the masks read with no label table around them (`NO_TABLE`), which the
    /// engine's debug check reports (EM1). A DEBUG engine only: 0 B in release.
    debug: bool = false,
    /// The HTML output tells `misplaced` for each MISPLACED op (Blitz, `H.misplaced_report`).
    /// false (the web, whose apps carry no such op): the call is not compiled in, 0 B.
    misplaced: bool = false,
    /// The host reads the `|capture`, samples, `|lock` and `|outside` flags of a pointer handler
    /// (EV1: `Handler.capture`, `samples`, `lock`, `outside`; the web, Blitz, macOS, DVUI).
    /// false: not compiled in, 0 B.
    pointer: bool = false,
    /// The host has the lazy slot (WN): op LAZY is a SLOT_LAZY. false: it does not know op LAZY (0 B).
    lazy: bool = false,
};

/// `Op` has the fields code, n, a, b (type `S`) and text, keys, act, branch (type `F`).
/// `gates` are the gates of the ops (`Template.gates_of`): op EACH_SEL with `n` 2 + k uses gates[k].
/// `strOf` gives the bytes of an `S`. Ops must live as long as the templates.
pub fn Compiler(comptime Op: type, comptime S: type, comptime F: type, comptime strOf: fn (*const S) []const u8, comptime opts: Options) type {
    const html = opts.output == .html;
    const use_gates = opts.gates;
    const use_sets = opts.sets;
    const PFlag = if (opts.pointer) bool else void;
    const pflag_off: PFlag = if (opts.pointer) false else {};
    return struct {
        /// A hole on a node ref. A boolean hole gives "" for false. HTML: the style
        /// holes of an element come last, one after the other. Tree: `attr` is the
        /// attribute index within the node (NONE for a text hole).
        /// `deps`: the fields the hole reads (ALL: unknown). `name` points to the `a` of its op
        /// (the engine reads the op's `n` for the reader mark of a derive).
        /// HTML: `raw`, the raw text element of a text hole, whose value the engine does not
        /// write when it would end the element (`endsRaw`). `raw_n` (not 0): the hole is in
        /// the raw text group of its element (`rawGroup`), whose `raw_n` child ops are one
        /// text; `raw_at`, the place of its own op among them.
        pub const Hole = if (html)
            struct { kind: u8, ref: u32, name: *const S, f: F, deps: Deps = all_deps, raw: Raw = .none, raw_n: u8 = 0, raw_at: u8 = 0 }
        else
            struct { kind: u8, ref: u32, name: *const S, f: F, attr: u32, deps: Deps = all_deps };

        // The group mark of a raw text hole takes no bytes: it is in the padding.
        comptime {
            if (html) std.debug.assert(@sizeOf(Hole) == @sizeOf(struct { kind: u8, ref: u32, name: *const S, f: F, deps: Deps, raw: Raw }));
        }

        /// All handlers of one element for one event: `acts[off..off+len]`, run in order.
        /// `mode`: MODE_UP when one of them writes the list around its item, MODE_QUIET
        /// (MODE_SHAPE) when all of them are selects (shape) and have the same origin.
        /// `deps`: the set of paths they write, a write set id (`writeMask` gives its read
        /// bits; ALL: unknown; 0: nothing).
        /// `name`: the event, without the write labels that follow it after a space
        /// (`"input draft"`, docs/BOINK_WRITES.md 3.1); `event` is the op's whole text.
        /// `reply`: the write set of its replies and task writes: the labels of the label
        /// scope around it (its zoom, docs/BOINK_WRITES.md 3.5), or all; with writer tokens
        /// among its labels, their writer list (`writerSet`). Not `deps`: a
        /// template's write set covers the handler's own statements only.
        /// `drop_self`: every act of the event is a drop-self `remove_if` (`n` 1 on its op):
        /// it removes its own item from a stored list, or nothing (docs/BOINK_WRITES.md 3.3).
        /// `edits`: the list it changes only by edit reports (`=path` among its labels, W5;
        /// it is in `deps` too: every other reader of the list refreshes). 0 for two or
        /// more lists: a report does not name its list, so they reconcile in full (ED1).
        /// `arms`: its arm tables, a record of `WIDS` (`armTables`), or 0: it does not
        /// narrow (docs/BOINK_RUN_WRITES.md 3.3, V1).
        /// `prevent`, `stop` (JF4): one act of the event has `|prevent` (`n` 4) or `|stop`
        /// (`n` 8): the host cancels the event's default action (preventDefault), or runs no
        /// handler on an ancestor after this one (stopPropagation). A host ORs them over the
        /// handlers the event runs.
        pub const Handler = struct {
            ref: u32,
            event: *const S,
            name: []const u8,
            off: u32,
            len: u32,
            mode: u8,
            deps: Deps = if (use_sets) 0 else {},
            reply: Deps = if (use_sets) ALL else {},
            drop_self: bool = false,
            edits: Deps = if (use_sets) 0 else {},
            arms: u32 = 0,
            prevent: bool = false,
            stop: bool = false,
            /// EV1: `|capture`, a samples reader, `|lock` of one act of the event (ORed as `prevent`);
            /// `Options.pointer` hosts only, else no field (0 B).
            capture: PFlag = pflag_off,
            samples: PFlag = pflag_off,
            lock: PFlag = pflag_off,
            /// `|outside` of one act of the event (`Options.pointer` hosts only).
            outside: PFlag = pflag_off,

            /// The mode of a host that has no wire word of the ON op (macOS): the mode bits and the
            /// modifier bits of `Attr.On` (32 `|prevent`, 64 `|stop`, 128 `|capture`, 256 samples,
            /// 512 `|lock`, 1024 `|outside`).
            pub fn modeWord(h: *const @This()) u32 {
                var m: u32 = @as(u32, h.mode) | (if (h.prevent) @as(u32, 32) else 0) | (if (h.stop) @as(u32, 64) else 0);
                if (opts.pointer) {
                    if (h.capture) m |= 128;
                    if (h.samples) m |= 256;
                    if (h.lock) m |= 512;
                    if (h.outside) m |= 1024;
                }
                return m;
            }

            /// The handler word of the ON op: index `k`, `WIRE_PREVENT` and `WIRE_STOP`, and with
            /// `Options.pointer` `WIRE_CAPTURE`, `WIRE_SAMPLES`, `WIRE_LOCK` and `WIRE_OUTSIDE`.
            pub fn wire(h: *const @This(), k: u32) u32 {
                std.debug.assert(k <= WIRE_INDEX);
                var w = k | (if (h.prevent) WIRE_PREVENT else 0) | (if (h.stop) WIRE_STOP else 0);
                if (opts.pointer) w |= (if (h.capture) WIRE_CAPTURE else 0) | (if (h.samples) WIRE_SAMPLES else 0) | (if (h.lock) WIRE_LOCK else 0) | (if (h.outside) WIRE_OUTSIDE else 0);
                return w;
            }
        };
        /// A dynamic child at an anchor (a comment, or an anchor node). `child` is the template index
        /// of the item or part. `text` is the flag of a show, the key
        /// of a switch, or the selected key of an each with a selection. Fields a
        /// kind does not use hold a stub.
        /// `gated`: an `each` with a gate, or a SLOT_GATE; `diff` is the gate.
        /// `deps`: the fields `text` reads, `keys_deps` the fields `keys` reads (ALL: unknown).
        /// A switch has no `keys` (its `keys_deps` is ALL). A derive of `n` 1 keeps its place
        /// there (a write set).
        /// `once`: a switch whose branch does not read the key (`Key`, op 6 with `n` 1 or 2):
        /// one template for every key, remounted when the key changes.
        /// `stored`: the each shows a stored list index for index (a stored mark before its
        /// op, W5): an edit report of a handler that names its list applies to it.
        /// The `deps` of an `each_with` (op 9, `n` 1) on a host with sets: what its items
        /// watch, when the each is directly under a pair scope (`rows|shared`, its second
        /// side) or its op's `b` states the set (boink: the outer fields the items read); else
        /// all. A write that overlaps them refreshes every item, an item write too (W4, C2).
        /// `ix`: the IX_SELF and IX_OUTER bits of the index mark before the each (0: none);
        /// `ix_bit` the number of the read bit of its index path (with IX_SELF and sets;
        /// IX_ALL for `/` or for paths of more than one bit; `ixDeps` gives the read bits).
        /// Two bytes, not a `Deps`: they fit in the padding, so `Slot` does not grow (a larger
        /// `Slot` costs about 800 B of wasm, IX1).
        /// `ctx`: a switch, await or derive (whose child the engine compiles on its own, at
        /// run time): the label context where the slot is, an id of `context` (0: none). The
        /// engine seeds the child's compile with it (`SEED`, LC1). In the padding on wasm32.
        pub const Slot = struct {
            kind: u8,
            ref: u32,
            text: F,
            keys: F,
            child: u32,
            key: *const S,
            branch: F,
            diff: F,
            gated: bool = false,
            once: bool = false,
            deps: Deps = all_deps,
            keys_deps: Deps = all_deps,
            stored: bool = false,
            fold: bool = false,
            ix: u8 = 0,
            ix_bit: u8 = IX_ALL,
            ctx: Ctx = no_ctx,
            /// PF1: the field table of the stored mark (a record of `WIDS`, 0: none).
            fields: Ctx = no_ctx,
            /// HTML: the namespace of the slot's place, where a child that the engine compiles on
            /// its own is printed (`NS_SEED`).
            ns: Ns = .html,

            /// The read bits of the index path of the each (ALL: all).
            pub fn ixDeps(sl: *const @This()) u64 {
                return if (sl.ix_bit == IX_ALL) ALL else @as(u64, 1) << @intCast(sl.ix_bit);
            }
        };
        /// A subscription. Tree: `ref` is its zero-size node.
        /// `mode` and `deps`: those of its handler, from the op's `n` (bits 0 to 2 the mode;
        /// bit 3 set: the write set in bits 4 and up), as for a handler (E2). A task node
        /// with writer tokens leading its `b`: their writer list, as `Handler.reply`.
        /// `reply`: the write set of its replies and tasks, as `Handler.reply`: that writer
        /// list, else the label scope (all at the root), never the narrower `deps`.
        pub const Sub = if (html)
            struct { kind: *const S, arg: *const S, act: F, mode: u8 = 0, deps: Deps = all_deps, reply: Deps = all_deps }
        else
            struct { ref: u32, kind: *const S, arg: *const S, act: F, mode: u8 = 0, deps: Deps = all_deps, reply: Deps = all_deps };

        /// A node prototype (tree). `name`: the tag of an element, the text of a static text,
        /// the kind of a subscription; `arg`: the argument of a subscription.
        /// `attr_off`/`attr_len`: the element's attributes in `Template.attrs`.
        pub const Proto = struct { kind: ProtoKind, parent: u32, name: *const S, arg: *const S, attr_off: u32 = 0, attr_len: u32 = 0 };
        /// An attribute in op order (tree): `code` STATIC (`value` is the value) or a hole
        /// code ATTR, PROP, BOOL, STYLE (`hole` is its index in `holes`).
        pub const Attr = struct { code: u8, name: *const S, value: *const S, hole: u32 };

        /// A read set (read bits) or a write set (0, ALL or a set id, `writeSet`): zero-size
        /// in a host without sets.
        pub const Deps = if (use_sets) u64 else void;
        const all_deps: Deps = if (use_sets) ALL else {};
        /// A label context id (`Slot.ctx`): zero-size in a host without sets.
        pub const Ctx = if (use_sets) u32 else void;
        const no_ctx: Ctx = if (use_sets) 0 else {};

        pub const Template = if (html) struct {
            html: []u8,
            refs: []u32,
            nrefs: u32,
            first: u32,
            last: u32,
            lead: u32,
            holes: []Hole,
            handlers: []Handler,
            acts: []F,
            slots: []Slot,
            subs: []Sub,
            /// How many of its slots are derives (op DERIVE, `n` 1; slot kind DERIVE, in op order).
            nderives: u32 = 0,
            /// ANIM_* bits of its own elements (4.1 of docs/ANIMATION_DESIGN.md).
            anim: u8 = 0,

            /// For a native host that frees everything at exit (the desktop engine).
            pub fn deinit(t: *const @This(), gpa: Allocator) void {
                inline for (.{ "html", "refs", "holes", "handlers", "acts", "slots", "subs" }) |f| gpa.free(@field(t, f));
            }
        } else struct {
            protos: []Proto,
            attrs: []Attr,
            /// Top-level nodes: `first` and `last` (prototype indexes).
            first: u32,
            last: u32,
            /// 1 + the slot whose anchor is the first top-level node, or 0.
            lead: u32,
            holes: []Hole,
            handlers: []Handler,
            acts: []F,
            slots: []Slot,
            subs: []Sub,
            /// How many of its slots are derives (op DERIVE, `n` 1; slot kind DERIVE, in op order).
            nderives: u32 = 0,
            /// ANIM_* bits of its own elements, as in the HTML output (the DVUI tween player,
            /// T18 macOS).
            anim: u8 = 0,

            pub fn nrefs(t: *const @This()) u32 {
                return @intCast(t.protos.len);
            }

            pub fn deinit(t: *const @This(), gpa: Allocator) void {
                inline for (.{ "protos", "attrs", "holes", "handlers", "acts", "slots", "subs" }) |f| gpa.free(@field(t, f));
            }

            /// The prototypes as a sink sees them. The caller frees `descs` and `attrs`.
            pub fn describe(t: *const @This(), gpa: Allocator) Allocator.Error!struct { descs: []ProtoDesc, attrs: []AttrDesc } {
                const attrs = try gpa.alloc(AttrDesc, t.attrs.len);
                errdefer gpa.free(attrs);
                for (t.attrs, attrs) |a, *d| d.* = .{ .code = a.code, .name = strOf(a.name), .value = strOf(a.value) };
                const descs = try gpa.alloc(ProtoDesc, t.protos.len);
                for (t.protos, descs) |p, *d| d.* = .{ .kind = p.kind, .parent = p.parent, .name = strOf(p.name), .arg = strOf(p.arg), .attrs = attrs[p.attr_off..][0..p.attr_len] };
                return .{ .descs = descs, .attrs = attrs };
            }
        };

        const Builder = if (html) struct {
            html: std.ArrayList(u8) = .empty,
            refs: std.ArrayList(u32) = .empty,
            nrefs: u32 = 0,
            holes: std.ArrayList(Hole) = .empty,
            handlers: std.ArrayList(Handler) = .empty,
            acts: std.ArrayList(F) = .empty,
            slots: std.ArrayList(Slot) = .empty,
            subs: std.ArrayList(Sub) = .empty,
            nderives: u32 = 0,
            path: std.ArrayList(u32) = .empty,
            /// Inside a raw text element (`style`, `script`): text is written as it is. Its
            /// static text since the start tag or the last hole or slot anchor starts at `raw_at`
            /// in `html` (an anchor's `<!--` is not text; a hole's value is checked alone).
            raw: Raw = .none,
            raw_at: usize = 0,
            /// In a raw text group (`rawGroup`): its count of child ops (0: none), the ref of
            /// its one anchor, and the place of the op at hand.
            group: u8 = 0,
            group_at: u8 = 0,
            group_ref: u32 = 0,
            /// The namespace of the place at hand (the children of the open element).
            ns: Ns = .html,
            anim: u8 = 0,
        } else struct {
            protos: std.ArrayList(Proto) = .empty,
            attrs: std.ArrayList(Attr) = .empty,
            holes: std.ArrayList(Hole) = .empty,
            handlers: std.ArrayList(Handler) = .empty,
            acts: std.ArrayList(F) = .empty,
            slots: std.ArrayList(Slot) = .empty,
            subs: std.ArrayList(Sub) = .empty,
            nderives: u32 = 0,
            anim: u8 = 0,
        };

        // HTML: DOM nodes so far in a child list, and whether the last one is static
        // text. Tree: the parent prototype of the child list.
        const Walk = if (html) struct { n: u32 = 0, text: bool = false } else struct { parent: u32 };

        gpa: Allocator,
        ops: []const Op,
        gates: []const F,
        /// Adds a finished template and gives its index.
        sink: *anyopaque,
        add: *const fn (*anyopaque, Template) Allocator.Error!u32,
        /// Tree: a stub `S` ("") for prototypes without a name.
        empty: if (html) void else *const S,
        /// The label table around the current op: names split by a space ("": none).
        table: []const u8 = "",
        /// The labels of the label scope around the current op, full paths split by a
        /// space ("": none). An empty token names them; a name joins to each of them.
        scope: []const u8 = "",
        /// The paths of the write base around the current op (BASE_MARK), "": none.
        base: []const u8 = "",
        /// Under an op KEYED of a kind the host does not know: every set is all.
        opaque_: bool = false,
        /// Under a pair scope (`rows|sel`): its two sides, joined to the scopes around it.
        /// The `each` op at `pair_at` reads its keys from the first and its selection
        /// from the second; a select handler writes the second, an `on_list` the first.
        pair: [2][]const u8 = .{ "", "" },
        pair_at: usize = std.math.maxInt(usize),
        /// The each op after a stored mark (a label scope whose labels are `=`, as L3
        /// `each` puts around its op): it shows the stored list index for index (W5).
        stored_at: usize = std.math.maxInt(usize),
        /// The field table of that stored mark (`fieldTable`, PF1), taken by its each.
        stored_fields: Ctx = if (use_sets) 0 else {},
        /// The index mark before the next each (IX1): its bits and read bits, which that
        /// each takes (`Slot.ix`, `Slot.ix_bit`) before its items compile.
        ix_next: u8 = 0,
        ix_next_deps: Deps = if (use_sets) 0 else {},
        /// The frames of the write bases with an id around the current op (JF7), innermost
        /// first, each `1 id 0 scope 0 base`: the text the label context carries.
        uses: []const u8 = "",
        /// The element nesting at the op at hand (D11).
        depth: u32 = 0,

        const Self = @This();

        /// The masks read with no label table around them since the engine last looked (they
        /// read all; `setOf`). Counted only with `opts.debug` (EM1).
        pub var NO_TABLE: u32 = 0;

        /// The ops are the child of a derive with `n` 0 (the engine sets it while it compiles
        /// one): a read outside any label scope is a read of DERIVE_PLACE, not of all.
        pub var IN_DERIVE: bool = false;
        /// The label context for the next compile (`Slot.ctx` of the slot whose child it is;
        /// the engine sets it, the compile takes it). 0: none, the root (LC1).
        pub var SEED: u32 = 0;
        /// The namespace of the place of the next compile (`Slot.ns`; the engine sets it, the
        /// compile takes it). The root is HTML.
        pub var NS_SEED: Ns = .html;
        /// The text of the seed of the compile at hand, when the child is not bounded: while
        /// it is the scope in effect (no scope of the child's own around the op), names join
        /// to it but the empty label is all (or DERIVE_PLACE), as at the root (LC1: the
        /// producers write a branch, part or derive child for a root default, BOINK_WRITES
        /// 3.2). Its own scopes are other texts, so they bound it, as inline.
        var SEED_AT: ?[*]const u8 = null;

        // ---- The paths of the app (sets, H1, docs/BOINK_CONSOLIDATE.md 12). Every path
        // that a set names is kept once. A read path gets the next of 63 read bits; past
        // them read paths share bit 63 (OVERFLOW), which every write of something wakes. A
        // write set is a list of path ids, as a `Deps` 0 (nothing), ALL (all) or its set
        // id: an opaque value to the hosts, which make only 0 and ALL themselves (Blitz's
        // `ALL_WRITES`). A set never changes its paths, so its id stays good while the app
        // runs (a pending reply keeps it, also over a dev swap). No table has a cap: no
        // write is all because of a table limit.
        //
        // Two arenas, a `u8` list and a `u32` list, as the rest of the compiler uses (no new
        // list code in the wasm, W6): a path is its read bit, its length (2 bytes) and its
        // bytes in `PTEXT`, and its id is where it starts; a set is its length and its path
        // ids in `WIDS`, and its id is where it starts + 1.

        //
        // A writer list (X2b) is a record in `WIDS` too: its length and the set id of each
        // writer (NO_SET for ALL). Its value, the `Deps` a task keeps, is its id shifted to
        // bits 32 and up, so it is never a set id, 0 or ALL. As a set it is the empty own set
        // of its task: `writeMask` gives 0 and `setIds` none.

        var PTEXT: std.ArrayList(u8) = .empty;
        var WIDS: std.ArrayList(u32) = .empty;
        /// A label context id (`context`, LC1): bit 0 opaque, bit 1 bounded, and from bit 2
        /// 1 + the id of its scope's text in the path table (0: none). The text has no read
        /// bit, so no write mask meets it. At most CTX_MAX bytes; a longer scope is opaque
        /// (every set all: wide, never stale).
        const CTX_OPAQUE: u32 = 1;
        const CTX_BOUNDED: u32 = 2;
        const CTX_MAX = 512;
        const NO_SET: u32 = 0xFFFF_FFFF;
        /// Writers past this many in one handler or node write all (`writerSet`).
        const MAXW = 32;
        /// Field table entries of a stored mark: a `patch` mask has at most 18 digits.
        const MAXF = 58;
        /// Arm table entries of one handler (`armTables`).
        const MAXA = 128;
        /// The path ids of the write set being made: `pathSet` adds, `newSet` takes them.
        /// Empty between two sets.
        var ACC: std.ArrayList(u32) = .empty;
        var NREAD: u32 = 0;
        const MAXR = 63;
        const OVERFLOW: u64 = 1 << MAXR;
        const NO_BIT: u8 = 0xFF;
        /// A path's bytes start after its read bit and its length.
        const PHEAD = 3;

        /// Distinct read paths of the app so far (those past the 63 read bits too).
        pub fn readPaths() u32 {
            return NREAD;
        }

        /// Path `s` as a read (its read bit) or a write (its id goes to `ACC`; bit 0 marks
        /// "something", `writeSet` makes the set). A new path is kept, and a new read path
        /// gets the next read bit. No overlap work here: `writeMask` does it, so a read path
        /// compiled later wakes older writes. A path of 64 KB or more is all. Out of memory
        /// traps, as elsewhere in the host: no error union in the walk.
        noinline fn pathSet(gpa: Allocator, s: []const u8, read: bool) u64 {
            if (s.len > 0xFFFF) return ALL;
            const k = pathId(gpa, s);
            if (!read) {
                addId(gpa, &ACC, k);
                return 1;
            }
            const bt = &PTEXT.items[k];
            if (bt.* == NO_BIT) {
                bt.* = @intCast(@min(NREAD, MAXR));
                NREAD += 1;
            }
            return @as(u64, 1) << @intCast(bt.*);
        }

        /// The id of path `s` for the frame loop (`Engine.frameInit`), kept now if it is new.
        pub fn framePath(gpa: Allocator, s: []const u8) u32 {
            return pathId(gpa, s[0..@min(s.len, 0xFFFF)]);
        }

        /// A write set of the paths `ids` of `framePath` (0 when there is none).
        pub fn frameSet(gpa: Allocator, ids: []const u32) u64 {
            for (ids) |k| addId(gpa, &ACC, k);
            return newSet(gpa, 0);
        }

        /// The id of text `s` (under 64 KB) in the path table, kept now if it is new.
        noinline fn pathId(gpa: Allocator, s: []const u8) u32 {
            var k: u32 = 0;
            while (k < PTEXT.items.len and !sameStr(pathAt(k), s)) k = nextPath(k);
            if (k == PTEXT.items.len) {
                PTEXT.appendSlice(gpa, &.{ NO_BIT, @truncate(s.len), @truncate(s.len >> 8) }) catch @trap();
                PTEXT.appendSlice(gpa, s) catch @trap();
            }
            return k;
        }

        /// The id of the path after path `k`.
        fn nextPath(k: u32) u32 {
            return k + PHEAD + @as(u32, @intCast(pathAt(k).len));
        }

        /// The path with id `k` (an id of `setIds`). It points into the path table: good
        /// until the next new path.
        pub fn pathAt(k: u32) []const u8 {
            const t = PTEXT.items;
            return t[k + PHEAD ..][0 .. @as(u32, t[k + 1]) | @as(u32, t[k + 2]) << 8];
        }

        /// The text of read set `m` (the `deps` of a hole or slot), as `boink explain` prints a
        /// read set: its paths split by a space, in the order the app first read them; `all` for
        /// ALL, `none` for the empty set. Bit 63 stands for every path past the 63rd, so it lists
        /// all of them. The place of a derive is `(derive)`. For the reactivity counters of the
        /// check and spec hosts (RT1a); a release host does not call it.
        pub fn readText(gpa: Allocator, m: u64, out: *std.ArrayList(u8)) Allocator.Error!void {
            if (m == ALL) return out.appendSlice(gpa, "all");
            if (m == 0) return out.appendSlice(gpa, "none");
            var first = true;
            var r: u32 = 0;
            while (r < PTEXT.items.len) : (r = nextPath(r)) {
                const bt = PTEXT.items[r];
                if (bt == NO_BIT or m & @as(u64, 1) << @intCast(bt) == 0) continue;
                if (!first) try out.append(gpa, ' ');
                first = false;
                const p = pathAt(r);
                try out.appendSlice(gpa, if (sameStr(p, DERIVE_PLACE)) "(derive)" else p);
            }
        }

        /// Append path id `k` to `l` unless it has it.
        fn addId(gpa: Allocator, l: *std.ArrayList(u32), k: u32) void {
            // A plain loop, not `std.mem.indexOfScalar` (vector code, W6).
            for (l.items) |x| if (x == k) return;
            l.append(gpa, k) catch @trap();
        }

        /// The write set of a write computed at a site (`m`: the OR of its `pathSet`s and
        /// set functions): ALL, 0 when it named no path, else a new set of the ids in
        /// `ACC`. Each set made here is new (no search for an equal one).
        fn writeSet(c: *Self, m: Deps) Deps {
            if (!use_sets) return {};
            return newSet(c.gpa, m);
        }

        /// ALL for `m` ALL, else a new set of the ids in `ACC` (0 when it is empty); `ACC`
        /// is empty after.
        noinline fn newSet(gpa: Allocator, m: u64) u64 {
            defer ACC.clearRetainingCapacity();
            if (m == ALL) return ALL;
            if (ACC.items.len == 0) return 0;
            return record(gpa, ACC.items);
        }

        /// The record of `WIDS` with `items`: its length, then `items`. A record equal to
        /// one already kept is that one (a switch branch compiled again and a join made
        /// again add nothing, so `WIDS` holds the distinct sets and tables of the app, V1).
        /// Gives its id (where it starts + 1).
        noinline fn record(gpa: Allocator, items: []const u32) u64 {
            const w = WIDS.items;
            var at: usize = 0;
            while (at < w.len) : (at += 1 + w[at]) if (std.mem.eql(u32, w[at + 1 ..][0..w[at]], items)) return at + 1;
            const id = WIDS.items.len + 1;
            WIDS.append(gpa, @intCast(items.len)) catch @trap();
            WIDS.appendSlice(gpa, items) catch @trap();
            return id;
        }

        /// The union of write sets `a` and `b`: ALL if one is ALL, the other if one is 0
        /// or both are the same set, else a new set with the paths of both.
        pub fn joinSets(gpa: Allocator, a: u64, b: u64) u64 {
            if (a == ALL or b == ALL) return ALL;
            if (a == 0 or a == b) return b;
            if (b == 0) return a;
            for ([2]u64{ a, b }) |w| for (setIds(w)) |k| addId(gpa, &ACC, k);
            return newSet(gpa, 0);
        }

        /// The path ids of write set `w` (none for 0, ALL and a writer list).
        pub fn setIds(w: u64) []const u32 {
            if (w == 0 or w == ALL or w >> 32 != 0) return &.{};
            const at: u32 = @intCast(w - 1);
            return WIDS.items[at + 1 ..][0..WIDS.items[at]];
        }

        /// The read bits that write set `w` wakes: those of the read paths with a bit of
        /// their own that a path of `w` overlaps (read paths compiled after the handler
        /// too), and bit 63, which the read paths past the 63 bits share and a hole with no
        /// labels (ALL) has: it may read what `w` wrote, also when no labelled hole reads
        /// it. ALL for a write of all; 0 for a write of nothing.
        pub fn writeMask(w: u64) u64 {
            return maskOf(w, false);
        }

        /// `writeMask`, or with `keys` `keysMask` (one loop for both, W7: smaller wasm).
        noinline fn maskOf(w: u64, keys: bool) u64 {
            if (w == ALL) return ALL;
            // A writer list: the empty own set of its task.
            if (w == 0 or w >> 32 != 0) return 0;
            var m: u64 = OVERFLOW;
            var r: u32 = 0;
            while (r < PTEXT.items.len) : (r = nextPath(r)) {
                // No read bit, or bit 63 (in `m` already).
                const bt = PTEXT.items[r];
                if (bt >= MAXR) continue;
                const q = pathAt(r);
                for (setIds(w)) |k| {
                    const p = pathAt(k);
                    if (overlaps(p, q) and !(keys and keepsList(p, q))) m |= @as(u64, 1) << @intCast(bt);
                }
            }
            return m;
        }

        /// W6: write set `w` has a path with an item segment (`rows[].n`).
        pub fn hasItems(w: u64) bool {
            for (setIds(w)) |k| if (hasItem(pathAt(k))) return true;
            return false;
        }

        /// W6: the read bits that write set `w` wakes in the keys of a stored each: as
        /// `writeMask`, less the read path of a list whose structure a path of `w` keeps
        /// (`keepsList`), unless another path of `w` wakes it.
        pub fn keysMask(w: u64) u64 {
            return maskOf(w, true);
        }

        /// The write set of one write of a task that keeps `w` (`Handler.reply`, `Sub.reply`)
        /// through writer tag `tag` (`mode >> 8` of an `Io` write: writer `tag - 1`; 0 no
        /// writer). For a writer list: the set of that writer, 0 for tag 0 (the own set), ALL
        /// past its end. For any other `w`: `w`, whatever the tag (a writer that the start site
        /// names no token for writes inside the task's place, so the task's set covers it).
        pub fn writerSet(w: u64, tag: u32) u64 {
            if (w == ALL or w >> 32 == 0) return w;
            if (tag == 0) return 0;
            const at: usize = @intCast((w >> 32) - 1);
            if (tag > WIDS.items[at]) return ALL;
            return wid(at + tag);
        }

        /// V1: write set `w` joined with the sets of the entries of an arm table (at `at`
        /// in `WIDS`) that the bits of `mask` name, as one set. `record` keeps one of each,
        /// so a mix of arms that ran before, or one arm alone, makes no new set.
        pub noinline fn joinArms(gpa: Allocator, w: u64, at: usize, mask: u64) u64 {
            var m: u64 = if (w == ALL) ALL else 0;
            for (setIds(w)) |k| addId(gpa, &ACC, k);
            var x = mask;
            while (x != 0) : (x &= x - 1) {
                const s = wid(at + @ctz(x));
                if (s == ALL) m = ALL;
                for (setIds(s)) |k| addId(gpa, &ACC, k);
            }
            return newSet(gpa, m);
        }

        /// Entry `at` of `WIDS` as a `Deps`: NO_SET is ALL.
        pub fn wid(at: usize) u64 {
            const s = WIDS.items[at];
            return if (s == NO_SET) ALL else s;
        }

        /// V1 (docs/BOINK_RUN_WRITES.md 3.3): the arm tables of the acts of `event` in ops
        /// `k..end`, as one record of `WIDS` (shared with an equal one). For each act: its
        /// count, then the set of its base (the `#b<mask>` token after token 0 of its `b`,
        /// the static set) and of each arm (the `#<mask>` tokens after it). 0 when an act
        /// has no `#b` token: the handler does not narrow. An act's entries past the 63rd
        /// or the handler's past MAXA are left out: a report of one takes the static set.
        noinline fn armTables(c: *Self, k: usize, end: usize, event: []const u8) u32 {
            var tb: [MAXA]u32 = undefined;
            var n: usize = 0;
            for (k..end) |j| {
                if (!isAct(c.ops[j].code) or !sameStr(eventOf(c.str(j, "a")), event)) continue;
                const b = c.str(j, "b");
                const at = n;
                n += 1;
                var t: usize = 1;
                while (n < MAXA and t < 64) : (t += 1) {
                    const tk = tokenOf(b, t);
                    if (tk.len < 2 or tk[0] != '#' or (t == 1) != (tk[1] == 'b')) break;
                    // One set at a time (`ACC`); ALL is kept as NO_SET (`wid`).
                    tb[n] = @intCast(c.writeSet(c.setOf(tk[if (t == 1) 2 else 1..], ALL, false)) & NO_SET);
                    n += 1;
                }
                if (n == at + 1) return 0;
                tb[at] = @intCast(n - at - 1);
            }
            return @intCast(record(c.gpa, tb[0..n]));
        }

        /// The writer list of the writer tokens of `labels` (split by a space, up to the
        /// first empty token), or 0 when it has none. `lead`: only the tokens before the
        /// first one that is not a writer (a task node's `b`, where its name and key
        /// follow). One set per token, made now: its paths split by `+`, each under the label
        /// scope, as a handler label.
        noinline fn writersOf(c: *Self, labels: []const u8, lead: bool) u64 {
            var ids: [MAXW]u32 = undefined;
            var n: usize = 0;
            var k: usize = 0;
            while (true) : (k += 1) {
                const t = tokenOf(labels, k);
                if (t.len == 0) break;
                if (t[0] != '>') {
                    if (lead) break;
                    continue;
                }
                var m: u64 = 0;
                var from: usize = 1;
                for (1..t.len + 1) |e| if (e == t.len or t[e] == '+') {
                    m |= c.setOf(t[from..e], ALL, false);
                    from = e + 1;
                };
                const w = newSet(c.gpa, m);
                if (n < MAXW) {
                    ids[n] = if (w == ALL) NO_SET else @intCast(w);
                    n += 1;
                }
            }
            return if (n == 0) 0 else record(c.gpa, ids[0..n]) << 32;
        }

        /// The id of the label context at the current op (`Slot.ctx`, LC1): its scope, and
        /// whether it is opaque; 0 for none (the root). `bounded`: the child's default is the
        /// scope too (a `View.effect` branch: its task writes the scope around the switch),
        /// unless the op is at the unbounded root of a seeded child itself. Under a pair
        /// scope, 0: the sides do not cross (a `@local` or `@shared` in the child is read at
        /// the root, as before LC1; carrying them cost about 350 B of wasm). Equal scopes
        /// share one entry of the path table. A write base (AW14 D2) follows the scope after a
        /// 0 byte (`scope 0 base`); it crosses under a pair too.
        noinline fn context(c: *Self, bounded: bool) u32 {
            const flags: u32 = @as(u32, @intFromBool(c.opaque_)) | if (bounded and !c.atSeed()) CTX_BOUNDED else 0;
            if (c.scope.len + c.base.len + c.uses.len >= CTX_MAX) return CTX_OPAQUE;
            var buf: [CTX_MAX]u8 = undefined;
            var at: usize = 0;
            if (c.pair[0].len == 0) put(&buf, &at, c.scope);
            if (c.base.len > 0) {
                put(&buf, &at, "\x00");
                put(&buf, &at, c.base);
            }
            // The frames (JF7) after a 1 byte.
            put(&buf, &at, c.uses);
            if (at == 0) return flags & CTX_OPAQUE;
            return (pathId(c.gpa, buf[0..at]) + 1) << 2 | flags;
        }

        /// Compile from the root op in the label context `SEED` (and take it): the child of a
        /// slot keeps the context of its slot (LC1). Its text is copied: the path table grows
        /// while the child compiles.
        fn seeded(c: *Self) Allocator.Error!u32 {
            var p: usize = 0;
            const id = SEED;
            SEED = 0;
            var buf: [CTX_MAX]u8 = undefined;
            SEED_AT = null;
            if (use_sets and id != 0) {
                c.opaque_ = id & CTX_OPAQUE != 0;
                if (id >> 2 != 0) {
                    const t = pathAt((id >> 2) - 1);
                    @memcpy(buf[0..t.len], t);
                    // `scope 0 base`: a write base after the 0 byte (AW14 D2); the frames
                    // from the first 1 byte (JF7).
                    const e = byteAt(t, 1) orelse t.len;
                    const z = byteAt(t[0..e], 0) orelse e;
                    c.scope = buf[0..z];
                    if (z < e) c.base = buf[z + 1 .. e];
                    c.uses = buf[e..t.len];
                    if (id & CTX_BOUNDED == 0) SEED_AT = &buf;
                }
            }
            const ns = NS_SEED;
            NS_SEED = .html;
            return c.template(&p, ns);
        }

        /// The scope in effect is the seed of an unbounded child (`SEED_AT`).
        fn atSeed(c: *Self) bool {
            return c.scope.ptr == SEED_AT;
        }

        /// Free the paths and the write sets (a host that tears down at exit).
        pub fn freePaths(gpa: Allocator) void {
            PTEXT.clearAndFree(gpa);
            WIDS.clearAndFree(gpa);
            ACC.clearAndFree(gpa);
            NREAD = 0;
        }

        /// Token `k` of `b` read in side `k` of the pair scope when op `at` is the each
        /// right under it (or `at` is NONE_AT and a pair is open: side `k` of the handler's
        /// kind); else as `sets`.
        fn sideSets(c: *Self, b: []const u8, k: usize, at: usize, read: bool) Deps {
            if (!use_sets) return {};
            if ((at != c.pair_at and at != NONE_AT) or c.pair[k].len == 0) return c.sets(b, k, read);
            const outer = c.scope;
            defer c.scope = outer;
            c.scope = c.pair[k];
            return c.setOf(tokenOf(b, if (at == NONE_AT) 0 else k), ALL, read);
        }

        /// The set of token `k` of `b`: read bits (`read`), or a write set.
        fn sets(c: *Self, b: []const u8, k: usize, read: bool) Deps {
            if (!use_sets) return {};
            return c.setOf(tokenOf(b, k), ALL, read);
        }

        /// The set of token `t`, or with `t` "" of `mask` (a subscription's): a mask is
        /// over the label table, each bit the name at its place; a name is a path; each
        /// relative to the label scope. An empty token is the scope's labels, or all.
        noinline fn setOf(c: *Self, t: []const u8, mask_in: u64, read: bool) u64 {
            if (c.opaque_) return ALL;
            if (t.len > 0 and (t[0] < '0' or t[0] > '9')) return c.underScope(t, read);
            const mask = if (t.len > 0) depsOf(t, 0) else mask_in;
            if (mask == ALL) return c.underScope("", read);
            // A mask with no table names nothing: read all, never nothing (EM1). boink
            // always writes the table; a malformed or hand-written op list is told in DEBUG.
            if (c.table.len == 0) {
                if (opts.debug) NO_TABLE += 1;
                return ALL;
            }
            var m: u64 = 0;
            var x = mask;
            while (x != 0) : (x &= x - 1) {
                const name = tokenOf(c.table, @ctz(x));
                if (name.len == 0) return ALL;
                m |= c.underScope(name, read);
            }
            return m;
        }

        /// The write set of the labels after a handler's event: each name under the scope
        /// (under a write base, a relative name joins to the base: `underScope`).
        fn labelsSet(c: *Self, labels: []const u8) u64 {
            var m: u64 = 0;
            var k: usize = 0;
            while (tokenOf(labels, k).len > 0) : (k += 1) {
                const t = tokenOf(labels, k);
                // A writer token is not a write of the handler (`writersOf`).
                if (t[0] == '>') continue;
                m |= c.setOf(if (t[0] == '=') t[1..] else t, ALL, false);
            }
            return m;
        }

        /// The write set of the `=path` labels: the lists a handler changes only by its
        /// edit reports (W5). `=` alone is the scope's labels. Under a write base a relative
        /// `=path` joins to the base (`underScope`), as a write token does: a relative name in
        /// a component is relative to its base. boink writes no `=path` in a component
        /// (`editLists`), and `=/x` is unchanged.
        fn editsSet(c: *Self, labels: []const u8) u64 {
            var m: u64 = 0;
            var k: usize = 0;
            while (tokenOf(labels, k).len > 0) : (k += 1) {
                const t = tokenOf(labels, k);
                if (t[0] == '=') m |= c.setOf(t[1..], ALL, false);
            }
            return m;
        }

        /// Op `k` is a stored mark: a label scope whose labels are `=` (W5).
        fn isStoredMark(c: *Self, k: usize) bool {
            const o = &c.ops[k];
            if (o.code != KEYED) return false;
            const a = c.str(k, "a");
            // `=`, then the field table tokens (PF1: `= rows[].id rows[].label`).
            if (a.len == 0 or (o.n == 0) != (a[0] == LABEL_MARK) or (o.n != 0 and o.n != LABEL_SCOPE)) return false;
            const t = a[@intFromBool(o.n == 0)..];
            return t.len > 0 and t[0] == '=' and (t.len == 1 or t[1] == ' ');
        }

        /// PF1 (docs/BOINK_WRITES.md 3.4): the field table of the stored mark `a`, the
        /// tokens after its `=` (at most MAXF): the write set of each, as one record of
        /// `WIDS` (bit k of a `patch` mask is entry k; no token: an empty table).
        noinline fn fieldTable(c: *Self, a: []const u8) Ctx {
            if (!use_sets) return {};
            var tb: [MAXF]u32 = undefined;
            var n: usize = 0;
            const t = if (a[0] == LABEL_MARK) a[1..] else a;
            while (n < MAXF) : (n += 1) {
                const tk = tokenOf(t, n + 1);
                if (tk.len == 0) break;
                tb[n] = @intCast(c.writeSet(c.setOf(tk, ALL, false)) & NO_SET);
            }
            return @intCast(record(c.gpa, tb[0..n]));
        }

        /// PF1: the read bits that the fields of `mask` wake, bit k the entry k of the field table
        /// `at` (a `Slot.fields`; its length is the word before it): ALL when a bit is past it.
        /// As in the keys of a stored each (`keysMask`, PF3): an item label (`rows[].label`, a
        /// field no key reads) keeps the list, so it does not wake the list's own read (`rows`,
        /// which the keys of a boink each read); a key field (`rows.id`, no `[]`) or the whole
        /// item (`rows`) does, and the each reconciles in full. The holes of the items read
        /// their fields, which both forms wake.
        pub fn fieldsWake(gpa: Allocator, at: u32, mask: u64) u64 {
            if (mask >> @as(u6, @intCast(WIDS.items[at - 1])) != 0) return ALL;
            // `maskOf` with `keys`, not the `keysMask` wrapper: 9 B less in every web host.
            return maskOf(joinArms(gpa, 0, at, mask), true);
        }

        /// The set of paths `labels`, split by a space (a side of a pair: full paths).
        fn pathsOf(c: *Self, labels: []const u8, read: bool) u64 {
            var m: u64 = 0;
            var k: usize = 0;
            while (tokenOf(labels, k).len > 0) : (k += 1) m |= pathSet(c.gpa, tokenOf(labels, k), read);
            return m;
        }

        /// Path `name` under the label scope: each scope label joined with it at a dot
        /// (wider than one label, never wrong). "" is the scope labels themselves, or all
        /// outside any scope and at the root of an unbounded seeded child (`atSeed`). Under
        /// a write base (BASE_MARK) a relative name joins to the base instead, for a read as
        /// for a write (AW14b rule R); "" stays the label scope, so under a base a bare ""
        /// (or `=` alone) is the label scope, where AW14 D2's swap in `labelsSet` gave the
        /// base (boink writes no bare token in a component: `compEvent`). In a named base
        /// (CB1) the name joins to the token of its first segment only (`hasName`).
        fn underScope(c: *Self, name: []const u8, read: bool) u64 {
            // Under a pair, `@local` is its first side and `@shared` its second (an item of an
            // `each_with` writes its item, or the shared state). Without a pair `@shared` is the
            // field `shared` (what `Lens.shared({})` reads) and `@local` the scope (W4).
            if (std.mem.eql(u8, name, "@local")) return if (c.pair[0].len > 0) c.pathsOf(c.pair[0], read) else c.underScope("", read);
            if (std.mem.eql(u8, name, "@shared")) return if (c.pair[1].len > 0) c.pathsOf(c.pair[1], read) else c.underScope("shared", read);
            // `/path`: a path from the root, whatever the scope (`/` alone: all).
            if (name.len > 0 and name[0] == '/') return if (name.len == 1) ALL else pathSet(c.gpa, name[1..], read);
            if (name.len == 0 and (c.scope.len == 0 or c.atSeed())) return if (read and IN_DERIVE) pathSet(c.gpa, DERIVE_PLACE, true) else ALL;
            if (name.len == 0) return c.pathsOf(c.scope, read);
            const sc = if (c.base.len > 0) c.base else c.scope;
            if (sc.len == 0) return pathSet(c.gpa, name, read);
            if (inScope(sc, name)) return pathSet(c.gpa, name, read);
            // A named base (CB1): only the token of the bind `name` starts with; none: each token.
            const named = hasName(sc, name);
            var buf: [256]u8 = undefined;
            var m: u64 = 0;
            var k: usize = 0;
            while (true) : (k += 1) {
                const l = tokenOf(sc, k);
                if (l.len == 0) break;
                if (named and !nameIs(l, name)) continue;
                if (l.len + 1 + name.len > buf.len) return ALL;
                var at: usize = 0;
                joinTok(&buf, &at, l, name, named);
                m |= pathSet(c.gpa, buf[0..at], read);
            }
            return m;
        }

        /// The labels of a scope in scope `outer`: each label of `inner` (split by a
        /// space) that names an outer label (`inScope`) as it is, each other one joined to
        /// each outer label. The caller frees it when it is not `inner`.
        fn joinScope(c: *Self, outer: []const u8, inner: []const u8) []const u8 {
            if (outer.len == 0 and byteAt(inner, '/') == null) return inner;
            // Two passes: the length, then the text into one exact allocation. No
            // `ArrayList(u8)` growth or `toOwnedSlice` (smaller wasm, W6).
            const n = scopeText(outer, inner, null) orelse return "";
            const q = c.gpa.alloc(u8, n) catch @trap();
            _ = scopeText(outer, inner, q);
            return q;
        }

        /// The text of `joinScope` into `dst` (null: only its length); null for the root (`/`).
        fn scopeText(outer: []const u8, inner: []const u8, dst: ?[]u8) ?usize {
            var at: usize = 0;
            var j: usize = 0;
            while (tokenOf(inner, j).len > 0) : (j += 1) {
                const t = tokenOf(inner, j);
                // A named token (CB1, `name:path`) keeps its name; its path joins as a label does.
                const l = basePath(t);
                const nm = t[0 .. t.len - l.len];
                // `/path` is a path from the root; `/` alone is the root: no scope (all).
                if (l.len == 0 or l[0] == '/') {
                    if (l.len <= 1) return null;
                    if (at > 0) put(dst, &at, " ");
                    put(dst, &at, nm);
                    put(dst, &at, l[1..]);
                    continue;
                }
                if (outer.len == 0 or inScope(outer, l)) {
                    if (at > 0) put(dst, &at, " ");
                    put(dst, &at, nm);
                    put(dst, &at, l);
                    continue;
                }
                // In a named outer base, only the token of the bind `l` starts with (`x:tally.count`
                // in `tally:/total` is `x:total.count`); none: each token.
                const named = hasName(outer, l);
                var k: usize = 0;
                while (tokenOf(outer, k).len > 0) : (k += 1) {
                    if (named and !nameIs(tokenOf(outer, k), l)) continue;
                    if (at > 0) put(dst, &at, " ");
                    put(dst, &at, nm);
                    joinTok(dst, &at, tokenOf(outer, k), l, named);
                }
            }
            return at;
        }

        /// Token `t` of a base or label scope joined with relative name `name`, into `dst`
        /// (`put`). `named`: `t` is the token of the bind that `name` starts with (`nameIs`),
        /// whose path takes the place of that first segment (`tally:rows[].tally` and
        /// `tally.count` give `rows[].tally.count`); else the path, a dot and `name` (an item
        /// label, `[].n` of W6, joins with no dot: `rows[].n`).
        fn joinTok(dst: ?[]u8, at: *usize, t: []const u8, name: []const u8, named: bool) void {
            put(dst, at, basePath(t));
            if (named) return put(dst, at, name[firstSeg(name).len..]);
            if (name[0] != '[') put(dst, at, ".");
            put(dst, at, name);
        }

        /// Write `s` at `at.*` in `dst` (when there is one) and move `at` past it.
        noinline fn put(dst: ?[]u8, at: *usize, s: []const u8) void {
            if (dst) |d| @memcpy(d[at.*..][0..s.len], s);
            at.* += s.len;
        }

        /// Compile the one root node of `ops`. Child templates are added first.
        /// The tree output also takes `empty`, a stub `S` ("").
        pub const compile = if (html) compileHtml else compileTree;

        fn compileHtml(gpa: Allocator, ops: []const Op, gates: []const F, sink: *anyopaque, add: *const fn (*anyopaque, Template) Allocator.Error!u32) Allocator.Error!u32 {
            var c = Self{ .gpa = gpa, .ops = ops, .gates = gates, .sink = sink, .add = add, .empty = {} };
            return c.seeded();
        }

        fn compileTree(gpa: Allocator, ops: []const Op, gates: []const F, empty: *const S, sink: *anyopaque, add: *const fn (*anyopaque, Template) Allocator.Error!u32) Allocator.Error!u32 {
            var c = Self{ .gpa = gpa, .ops = ops, .gates = gates, .sink = sink, .add = add, .empty = empty };
            return c.seeded();
        }

        fn str(c: *Self, i: usize, comptime field: []const u8) []const u8 {
            return strOf(&@field(c.ops[i], field));
        }

        /// The anchor of a hole or a slot. In a raw text element, the check of static text
        /// (`endsRaw`) starts after it: the anchor's `<!--` is not text of the element.
        fn anchor(gpa: Allocator, b: *Builder) Allocator.Error!void {
            try b.html.appendSlice(gpa, ANCHOR);
            if (b.raw != .none) b.raw_at = b.html.items.len;
        }

        // One template from the node at `p.*`, in a place of namespace `ns`.
        fn template(c: *Self, p: *usize, ns: Ns) Allocator.Error!u32 {
            if (!html) return c.treeTemplate(p);
            const gpa = c.gpa;
            var b = Builder{ .ns = ns };
            defer b.path.deinit(gpa);
            var w = Walk{};
            try c.node(&b, &w, p);
            // A template has at least one top-level node, so a block always has a DOM range.
            const count = if (w.n == 0) blk: {
                try b.html.appendSlice(gpa, ANCHOR);
                break :blk 1;
            } else w.n;
            const first = try c.refOf(&b, &.{0});
            const last = try c.refOf(&b, &.{count - 1});
            var lead: u32 = 0;
            for (b.slots.items, 0..) |sl, i| {
                if (pathIs(b.refs.items, sl.ref, &.{0})) {
                    lead = @intCast(i + 1);
                    break;
                }
            }
            return c.add(c.sink, .{
                .html = try b.html.toOwnedSlice(gpa),
                .refs = try b.refs.toOwnedSlice(gpa),
                .nrefs = b.nrefs,
                .first = first,
                .last = last,
                .lead = lead,
                .holes = try b.holes.toOwnedSlice(gpa),
                .handlers = try b.handlers.toOwnedSlice(gpa),
                .acts = try b.acts.toOwnedSlice(gpa),
                .slots = try b.slots.toOwnedSlice(gpa),
                .subs = try b.subs.toOwnedSlice(gpa),
                .nderives = b.nderives,
                .anim = b.anim,
            });
        }

        fn treeTemplate(c: *Self, p: *usize) Allocator.Error!u32 {
            const gpa = c.gpa;
            var b = Builder{};
            var w = Walk{ .parent = NONE };
            try c.node(&b, &w, p);
            if (b.protos.items.len == 0) try b.protos.append(gpa, .{ .kind = .anchor, .parent = NONE, .name = c.empty, .arg = c.empty });
            var first: u32 = NONE;
            var last: u32 = 0;
            for (b.protos.items, 0..) |pr, k| {
                if (pr.parent != NONE) continue;
                if (first == NONE) first = @intCast(k);
                last = @intCast(k);
            }
            var lead: u32 = 0;
            for (b.slots.items, 0..) |sl, k| {
                if (sl.ref == first) {
                    lead = @intCast(k + 1);
                    break;
                }
            }
            return c.add(c.sink, .{
                .protos = try b.protos.toOwnedSlice(gpa),
                .attrs = try b.attrs.toOwnedSlice(gpa),
                .first = first,
                .last = last,
                .lead = lead,
                .holes = try b.holes.toOwnedSlice(gpa),
                .handlers = try b.handlers.toOwnedSlice(gpa),
                .acts = try b.acts.toOwnedSlice(gpa),
                .slots = try b.slots.toOwnedSlice(gpa),
                .subs = try b.subs.toOwnedSlice(gpa),
                .nderives = b.nderives,
                .anim = b.anim,
            });
        }

        // HTML: the ref of the node at `path`. One ref for each node.
        fn refOf(c: *Self, b: *Builder, path: []const u32) Allocator.Error!u32 {
            var at: usize = 0;
            var r: u32 = 0;
            while (at < b.refs.items.len) : (r += 1) {
                const len = b.refs.items[at];
                if (std.mem.eql(u32, b.refs.items[at + 1 .. at + 1 + len], path)) return r;
                at += 1 + len;
            }
            try b.refs.append(c.gpa, @intCast(path.len));
            try b.refs.appendSlice(c.gpa, path);
            b.nrefs += 1;
            return b.nrefs - 1;
        }

        fn pathIs(refs: []const u32, ref: u32, path: []const u32) bool {
            var at: usize = 0;
            var r: u32 = 0;
            while (r < ref) : (r += 1) at += 1 + refs[at];
            return std.mem.eql(u32, refs[at + 1 .. at + 1 + refs[at]], path);
        }

        // HTML: the ref of the next node of the current child list.
        fn here(c: *Self, b: *Builder, w: *const Walk) Allocator.Error!u32 {
            try b.path.append(c.gpa, w.n);
            defer _ = b.path.pop();
            return c.refOf(b, b.path.items);
        }

        // Tree: a new prototype.
        fn proto(c: *Self, b: *Builder, pr: Proto) Allocator.Error!u32 {
            try b.protos.append(c.gpa, pr);
            return @intCast(b.protos.items.len - 1);
        }

        // HTML: skip the node at `p.*` (the children of a void element).
        fn skip(c: *Self, p: *usize) void {
            const o = &c.ops[p.*];
            p.* += 1;
            switch (o.code) {
                EL => {
                    while (p.* < c.ops.len and isAttr(c.ops[p.*].code)) p.* += 1;
                    for (0..o.n) |_| c.skip(p);
                },
                EACH, EACH_SEL, SHOW, KEYED, AWAIT => c.skip(p),
                // Only a host with the lazy slot knows op LAZY (0 B for the others).
                else => if (opts.lazy and o.code == LAZY) c.skip(p),
            }
        }

        fn node(c: *Self, b: *Builder, w: *Walk, p: *usize) Allocator.Error!void {
            const gpa = c.gpa;
            const i = p.*;
            const o = &c.ops[i];
            p.* += 1;
            // The op's own flags: the high half of `n` is a reader mark (READER_SHIFT).
            const own = o.n & OWN_N;
            // A gate around the each of a pair scope: the pair goes to the each.
            if (use_sets and c.pair_at == i and o.code == EACH_SEL and own >= GATE_N) c.pair_at = p.*;
            // Without the gate engine a gate is transparent: its child takes its place.
            if (!use_gates and o.code == EACH_SEL and own >= GATE_N) return c.node(b, w, p);
            // Op KEYED makes no slot: a plain scope (`n` 0 with no label mark: its child, with
            // the sets of the scope around it), a label table (its child compiles with the
            // names of its masks), a label scope (`n` 1 or the mark: the sets under it are
            // relative to its labels, a pair with `|`), or a kind it does not know (its sets are all).
            const ka = if (o.code == KEYED) c.str(i, "a") else "";
            const marked = o.code == KEYED and o.n == 0 and ka.len > 0 and ka[0] == LABEL_MARK;
            const based = o.code == KEYED and o.n == 0 and ka.len > 0 and ka[0] == BASE_MARK;
            const slotted = o.code == KEYED and o.n == 0 and ka.len > 0 and ka[0] == SLOT_MARK;
            if (o.code == KEYED and o.n == 0 and !marked and !based and !slotted) {
                if (c.pair_at == i) c.pair_at = p.*;
                return c.node(b, w, p);
            }
            // A stored mark: no scope of its own. The each after it is stored (W5); it keeps
            // the pair scope this mark sits under.
            if (c.isStoredMark(i)) {
                c.stored_at = p.*;
                c.stored_fields = c.fieldTable(c.str(i, "a"));
                if (c.pair_at == i) c.pair_at = p.*;
                return c.node(b, w, p);
            }
            // The labels of a label scope (`n` 1, or `n` 0 with the mark: a plain scope returned above).
            const labels = if (marked or based) ka[1..] else ka;
            // An index mark (IX1): token 0 is `#`. No scope of its own, also without sets. The
            // each after it (after its stored mark) takes its bits and the read bits of its index
            // path. Inline, not a function of its own: smaller wasm.
            if (o.code == KEYED and o.n <= LABEL_SCOPE and labels.len > 0 and labels[0] == '#' and (labels.len == 1 or labels[1] == ' ')) {
                var k: usize = 1;
                while (tokenOf(labels, k).len > 0) : (k += 1) {
                    const t = tokenOf(labels, k);
                    if (t[0] == '^') c.ix_next |= IX_OUTER else {
                        c.ix_next |= IX_SELF;
                        if (use_sets) c.ix_next_deps |= c.setOf(t, ALL, true);
                    }
                }
                if (c.pair_at == i) c.pair_at = p.*;
                return c.node(b, w, p);
            }
            if (o.code == KEYED) {
                // Without sets a label scope is only its child: nothing to keep.
                if (!use_sets and (o.n == LABEL_SCOPE or marked or based or slotted or o.n == LABEL_TABLE)) return c.node(b, w, p);
                const saved = .{ c.table, c.opaque_, c.scope, c.pair, c.pair_at, c.base, c.uses };
                var owned: [3]?[]const u8 = .{ null, null, null };
                if (o.n == LABEL_TABLE) {
                    c.table = ka;
                } else if (based) {
                    // A write base (BASE_MARK): a relative one joins to the base around it,
                    // else to the label scope. The table around it is the parent's (EM1):
                    // the component's masks read their own table, or all.
                    // With an id after a 0 byte it keeps the state here as a frame (JF7).
                    c.table = "";
                    const z = byteAt(labels, 0);
                    const paths = labels[0 .. z orelse labels.len];
                    if (z) |k| {
                        const parts = [_][]const u8{ "\x01", labels[k + 1 ..], "\x00", c.scope, "\x00", c.base, c.uses };
                        var n: usize = 0;
                        for (parts) |t| n += t.len;
                        const q = c.gpa.alloc(u8, n) catch @trap();
                        n = 0;
                        for (parts) |t| put(q, &n, t);
                        owned[1] = q;
                        c.uses = q;
                    }
                    if (paths.len > 0 or z == null) {
                        const j = c.joinScope(if (c.base.len > 0) c.base else c.scope, paths);
                        if (j.ptr != paths.ptr) owned[0] = j;
                        c.base = j;
                    }
                } else if (slotted) {
                    // Slot content (JF7): the scope and base of the nearest frame of its owner,
                    // and the frames outside it. None: every set is all.
                    const u = c.uses;
                    c.opaque_ = true;
                    var s: usize = 0;
                    while (s < u.len) {
                        const e = if (byteAt(u[s + 1 ..], 1)) |k| s + 1 + k else u.len;
                        const z1 = s + 1 + (byteAt(u[s + 1 .. e], 0) orelse 0);
                        const z2 = z1 + 1 + (byteAt(u[z1 + 1 .. e], 0) orelse 0);
                        if (sameStr(u[s + 1 .. z1], ka[1..])) {
                            c.opaque_ = saved[1];
                            c.scope = u[z1 + 1 .. z2];
                            c.base = u[z2 + 1 .. e];
                            c.uses = u[e..];
                            break;
                        }
                        s = e;
                    }
                    c.table = "";
                    c.pair = .{ "", "" };
                    c.pair_at = std.math.maxInt(usize);
                } else if (o.n == LABEL_SCOPE or marked) {
                    // `scope("@local", ...)` in an item of an `each_with` under a pair: the
                    // scope is the item's side (`@shared`: the shared side), so a handler, a
                    // reply or a task write in it writes only that side (W6). The pair stays.
                    const half: ?usize = if (std.mem.eql(u8, labels, "@local")) 0 else if (std.mem.eql(u8, labels, "@shared")) 1 else null;
                    const in_side = use_sets and half != null and c.pair[half.?].len > 0;
                    if (in_side) c.scope = c.pair[half.?] else c.pair = .{ "", "" };
                    c.pair_at = std.math.maxInt(usize);
                    if (use_sets and labels.len > 0 and !in_side) {
                        if (byteAt(labels, '|')) |bar| {
                            // A pair: each side joined to the scope around it; the scope is both.
                            const sides = [2][]const u8{ labels[0..bar], labels[bar + 1 ..] };
                            for (sides, 0..) |side, k| {
                                const j = c.joinScope(c.scope, side);
                                if (j.ptr != side.ptr) owned[k] = j;
                                c.pair[k] = j;
                            }
                            const both = c.gpa.alloc(u8, c.pair[0].len + 1 + c.pair[1].len) catch @trap();
                            var at: usize = 0;
                            for ([3][]const u8{ c.pair[0], " ", c.pair[1] }) |s| put(both, &at, s);
                            owned[2] = both;
                            c.scope = both;
                            c.pair_at = p.*;
                        } else {
                            // Under a write base a relative label joins to the base (rule R).
                            const j = c.joinScope(if (c.base.len > 0) c.base else c.scope, labels);
                            if (j.ptr != labels.ptr) owned[0] = j;
                            c.scope = j;
                        }
                    }
                } else {
                    c.opaque_ = true;
                }
                defer {
                    c.table = saved[0];
                    c.opaque_ = saved[1];
                    c.scope = saved[2];
                    c.pair = saved[3];
                    c.pair_at = saved[4];
                    c.base = saved[5];
                    c.uses = saved[6];
                    for (owned) |j| if (j) |x| c.gpa.free(x);
                }
                return c.node(b, w, p);
            }
            switch (o.code) {
                // HTML: the parser joins adjacent static text into one node. Empty text gives no node.
                TEXT => {
                    const t = c.str(i, "a");
                    if (t.len == 0) return;
                    if (html) {
                        // In a raw text group the engine writes it (`rawGroup`).
                        if (b.group != 0) return;
                        // The HTML parser reads the text of `style` and `script` as it is
                        // (raw text): an escape there would reach the stylesheet as `&lt;`.
                        // A text that would end the element, with the text before it, is not written.
                        if (b.raw != .none) {
                            const at = b.html.items.len;
                            try b.html.appendSlice(gpa, t);
                            if (endsRaw(b.raw, b.html.items[b.raw_at..])) {
                                b.html.shrinkRetainingCapacity(at);
                                tell("the raw text", t);
                                return;
                            }
                        } else try escape(gpa, &b.html, t, false);
                        if (!w.text) w.n += 1;
                        w.text = true;
                    } else {
                        _ = try c.proto(b, .{ .kind = .text, .parent = w.parent, .name = &o.a, .arg = c.empty });
                    }
                },
                // HTML: a text hole is a comment in the template; the host puts a text node in
                // its place. Tree: a text node with a text cell.
                TEXT_OF => {
                    if (html) {
                        // In a raw text group: the group's one anchor (`rawGroup`).
                        const r = if (b.group != 0) b.group_ref else try c.here(b, w);
                        if (b.group == 0) try anchor(gpa, b);
                        try b.holes.append(gpa, .{ .kind = HOLE_TEXT, .ref = r, .name = &o.a, .f = o.text, .deps = c.sets(c.str(i, "b"), 0, true), .raw = b.raw, .raw_n = b.group, .raw_at = b.group_at });
                        w.* = .{ .n = w.n + 1 };
                    } else {
                        const r = try c.proto(b, .{ .kind = .hole_text, .parent = w.parent, .name = c.empty, .arg = c.empty });
                        try b.holes.append(gpa, .{ .kind = HOLE_TEXT, .ref = r, .name = &o.a, .f = o.text, .attr = NONE, .deps = c.sets(c.str(i, "b"), 0, true) });
                    }
                },
                EL => {
                    // D11: an element nested deeper than MAX_DEPTH is left out, with its attributes and children.
                    if (c.depth >= MAX_DEPTH) {
                        tell("the element nested deeper than 512", c.str(i, "a"));
                        p.* = i;
                        c.skip(p);
                        return;
                    }
                    c.depth += 1;
                    defer c.depth -= 1;
                    try c.element(b, w, i, p);
                    if (html) w.* = .{ .n = w.n + 1 };
                },
                EACH, EACH_SEL, SHOW, SWITCH, DERIVE, AWAIT, LAZY => {
                    // The derives of `n` 1 are the first slots of their template (slot k is derive k):
                    // one after another slot is a malformed template. `n` 0 (the child form) is any
                    // slot. DERIVE_NEW goes with `n` 1 only.
                    if (o.code == DERIVE and (own > 1 + DERIVE_NEW or own == DERIVE_NEW or (own & 1 == 1 and b.slots.items.len != b.nderives))) return error.OutOfMemory;
                    const r = if (html) r: {
                        const r = try c.here(b, w);
                        try anchor(gpa, b);
                        break :r r;
                    } else try c.proto(b, .{ .kind = .anchor, .parent = w.parent, .name = c.empty, .arg = c.empty });
                    if (use_gates and o.code == EACH_SEL and own >= GATE_N) {
                        if (own - GATE_N >= c.gates.len) return error.OutOfMemory; // malformed: the host traps on it
                        const diff = c.gates[own - GATE_N];
                        // A gate and the each after it are one gated each slot; a gate before
                        // any other node is a gated part with its own child template.
                        // A stored mark between the gate and its each (`Lift.each_eq`).
                        if (p.* + 1 < c.ops.len and c.isStoredMark(p.*) and c.ops[p.* + 1].code == EACH) p.* += 1;
                        if (p.* < c.ops.len and c.ops[p.*].code == EACH) {
                            const e = &c.ops[p.*];
                            p.* += 1;
                            const ix = c.takeIndex();
                            const child = try c.template(p, placeNs(b));
                            try b.slots.append(gpa, .{ .kind = SLOT_EACH, .ref = r, .text = e.text, .keys = e.keys, .child = child, .key = &e.a, .branch = e.branch, .diff = diff, .gated = true, .keys_deps = c.sets(strOf(&e.b), 0, true), .ix = ix.bits, .ix_bit = ix.bit });
                        } else {
                            const child = try c.template(p, placeNs(b));
                            try b.slots.append(gpa, .{ .kind = SLOT_GATE, .ref = r, .text = o.text, .keys = o.keys, .child = child, .key = &o.a, .branch = o.branch, .diff = diff, .gated = true });
                        }
                        if (html) w.* = .{ .n = w.n + 1 };
                        return;
                    }
                    const kind: u8 = switch (o.code) {
                        EACH => SLOT_EACH,
                        EACH_SEL => if (own == 1) SLOT_EACH_DEPS else SLOT_EACH_SEL,
                        SHOW => SLOT_SHOW,
                        DERIVE => DERIVE,
                        AWAIT => AWAIT,
                        // A host without the lazy slot fails on the op: it never mounts every row.
                        LAZY => if (opts.lazy) SLOT_LAZY else if (@import("builtin").is_test) return error.OutOfMemory else @trap(),
                        else => SLOT_SWITCH,
                    };
                    // An each other than the one of the pair scope: its items are outside the pair.
                    const pair = c.pair;
                    const labelled = use_sets and ((i == c.pair_at and pair[1].len > 0) or tokenOf(c.str(i, "b"), 1).len > 0);
                    if (use_sets and i != c.pair_at and o.code != SWITCH and o.code != SHOW and o.code != DERIVE and o.code != AWAIT) c.pair = .{ "", "" };
                    // Read before the items: the stored mark of an inner each sets it again.
                    const stored = (o.code == EACH or o.code == EACH_SEL or (opts.lazy and o.code == LAZY)) and c.stored_at == i;
                    const fields = if (stored) c.stored_fields else no_ctx;
                    // The index mark before it, read before the items too: an inner each has its own.
                    const ix = c.takeIndex();
                    // A lazy each's carrier: its options, then its range handler (`n` 2), a
                    // subscription of this template, then its item.
                    var key = &o.a;
                    if (opts.lazy and o.code == LAZY) {
                        if (p.* >= c.ops.len or c.ops[p.*].code != EL or c.ops[p.*].n == 0 or c.ops[p.*].n > 2) return error.OutOfMemory;
                        key = &c.ops[p.*].a;
                        p.* += 1;
                        if (c.ops[p.* - 1].n == 2) {
                            // The write labels of the handler are one label scope (`Lift.scope`) around its SUB.
                            const at = p.* + @intFromBool(p.* < c.ops.len and isLabelScope(c.ops[p.*].code, c.ops[p.*].n, c.str(p.*, "a")));
                            if (at >= c.ops.len or c.ops[at].code != SUB) return error.OutOfMemory;
                            try c.node(b, w, p);
                        }
                    }
                    const child = if (o.code == SWITCH or o.code == DERIVE) 0 else try c.template(p, placeNs(b));
                    if (use_sets) c.pair = pair;
                    // The sets: an each has its keys first, then its watched hole; a show or switch its hole.
                    const ob = c.str(i, "b");
                    const is_each = o.code == EACH or o.code == EACH_SEL or (opts.lazy and o.code == LAZY);
                    const deps0 = if (is_each) c.sideSets(ob, 1, i, true) else c.sets(ob, 0, true);
                    // An `each_with` that is not labelled watches all: its items read a shared
                    // part the sets do not name (under a plain label scope its scope missed a
                    // write of that part, W6). Every write refreshes all its items (C2).
                    const deps = if (use_sets and kind == SLOT_EACH_DEPS and !labelled) ALL else deps0;
                    try b.slots.append(gpa, .{
                        .kind = kind,
                        .ref = r,
                        .text = o.text,
                        .keys = o.keys,
                        .child = child,
                        .key = key,
                        // An await keeps the start of its task here (a slot has no `act`).
                        .branch = if (o.code == AWAIT) o.act else o.branch,
                        .diff = o.branch,
                        .once = o.code == SWITCH and (own == 1 or own == 2),
                        .deps = deps,
                        .keys_deps = if (is_each) c.sideSets(ob, 0, i, true) else if (o.code == DERIVE and own & 1 == 1) c.writeSet(c.sets(c.str(i, "a"), 0, false)) else all_deps,
                        .stored = stored,
                        .fields = fields,
                        .ix = ix.bits,
                        .ix_bit = ix.bit,
                        // The child of a switch, await or derive compiles on its own: it keeps
                        // the context here (LC1). A `View.effect` branch is bounded by it, and
                        // so is a switch or await child under a write base (LC1b): its "" is
                        // the use's scope, not all. A derive child keeps `DERIVE_PLACE`.
                        .ctx = if (use_sets and (o.code == SWITCH or o.code == AWAIT or o.code == DERIVE)) c.context((o.code == SWITCH and own == 2) or (c.base.len > 0 and o.code != DERIVE)) else no_ctx,
                        .ns = placeNs(b),
                    });
                    b.nderives += @intFromBool(o.code == DERIVE and own & 1 == 1);
                    if (html) w.* = .{ .n = w.n + 1 };
                },
                // HTML: a subscription is not a DOM node. Tree: a zero-size node, so it has a
                // place in document order.
                SUB => {
                    const mode: u8 = selectMode(@intCast(o.n & 7));
                    // Without bit 3 the set is the label scope's (all at the root), as for a
                    // handler with no labels (W3: boink scopes a set that does not fit in `n`).
                    // At the root of the branch of a `View.effect`: the scope around its switch
                    // (a bounded child, LC1). A task node with writer tokens (leading its `b`):
                    // its writer list (X2b).
                    const wl: u64 = if (use_sets and !c.opaque_ and sameStr(c.str(i, "a"), "task")) c.writersOf(c.str(i, "b"), true) else 0;
                    const deps: Deps = if (!use_sets) {} else if (wl != 0) wl else c.writeSet(if (o.n & 8 != 0) c.setOf("", o.n >> 4, false) else c.setOf("", ALL, false));
                    // A reply or task may write more than the handler's own statements.
                    const reply: Deps = if (!use_sets) {} else if (wl != 0) wl else c.writeSet(c.setOf("", ALL, false));
                    if (html) {
                        try b.subs.append(gpa, .{ .kind = &o.a, .arg = &o.b, .act = o.act, .mode = mode, .deps = deps, .reply = reply });
                    } else {
                        const r = try c.proto(b, .{ .kind = .sub, .parent = w.parent, .name = &o.a, .arg = &o.b });
                        try b.subs.append(gpa, .{ .ref = r, .kind = &o.a, .arg = &o.b, .act = o.act, .mode = mode, .deps = deps, .reply = reply });
                    }
                },
                else => {},
            }
        }

        /// The index mark for the each at hand (IX1), which it takes: none is left for the
        /// eaches in its items. A mark sits right before its each, so no other slot has one.
        fn takeIndex(c: *Self) struct { bits: u8, bit: u8 } {
            defer {
                c.ix_next = 0;
                c.ix_next_deps = if (use_sets) 0 else {};
            }
            const m: u64 = if (use_sets) c.ix_next_deps else ALL;
            return .{ .bits = c.ix_next, .bit = if (@popCount(m) == 1) @ctz(m) else IX_ALL };
        }

        // The element: HTML, the open tag with static attributes, holes and handlers, the
        // children and the close tag, with no name that HTML does not have (names.zig); tree, the element with its attributes (op order),
        // handlers and children.
        fn element(c: *Self, b: *Builder, w: *const Walk, i: usize, p: *usize) Allocator.Error!void {
            const gpa = c.gpa;
            const named = c.str(i, "a");
            const tag = if (!html or names.isTag(named)) named else tag: {
                tell("the tag", named);
                break :tag names.REFUSED;
            };
            const start = p.*;
            while (p.* < c.ops.len and isAttr(c.ops[p.*].code)) p.* += 1;
            const attrs = .{ .start = start, .end = p.* };
            // HTML: an element without holes, handlers or animation marks needs no ref.
            var dynamic = !html;
            const r = if (html) r: {
                try b.html.append(gpa, '<');
                try b.html.appendSlice(gpa, tag);
                // The animation marks (4.1). A marked element has a ref: the hosts find a
                // block's marked elements by its node handles.
                var bits: u8 = 0;
                for (attrs.start..attrs.end) |k| {
                    const a = &c.ops[k];
                    const name = c.str(k, "a");
                    if (opts.misplaced and a.code == MISPLACED) {
                        if (misplaced) |f| f(name, c.str(k, "b"));
                        continue;
                    }
                    // Style holes have a rule of their own (style.zig).
                    if (a.code >= STATIC and a.code <= BOOL and !names.isName(name)) {
                        tell("the attribute name", name);
                        continue;
                    }
                    if (a.code == STATIC) {
                        const value = c.str(k, "b");
                        bits |= animBits(name, value);
                        try b.html.append(gpa, ' ');
                        try b.html.appendSlice(gpa, name);
                        try b.html.appendSlice(gpa, "=\"");
                        try escape(gpa, &b.html, value, true);
                        try b.html.append(gpa, '"');
                    } else {
                        if (a.code == ATTR) bits |= animBits(name, null);
                        dynamic = true;
                    }
                }
                try b.html.append(gpa, '>');
                b.anim |= bits;
                if (bits != 0) dynamic = true;
                break :r if (dynamic) try c.here(b, w) else 0;
            } else try c.proto(b, .{ .kind = .element, .parent = w.parent, .name = &c.ops[i].a, .arg = c.empty, .attr_off = @intCast(b.attrs.items.len) });
            if (dynamic) {
                if (html) {
                    // Style holes go last, so the style holes of an element are one group.
                    for ([_]bool{ false, true }) |style| {
                        for (attrs.start..attrs.end) |k| {
                            const a = &c.ops[k];
                            const kind = holeKind(a.code, !opts.misplaced) orelse continue;
                            if ((kind == HOLE_STYLE) != style) continue;
                            if (!style and !names.isName(c.str(k, "a"))) continue;
                            try b.holes.append(gpa, .{ .kind = kind, .ref = r, .name = &a.a, .f = a.text, .deps = c.sets(c.str(k, "b"), 0, true) });
                        }
                    }
                } else {
                    // Attributes in op order; each hole knows its attribute index. The
                    // animation marks as in the HTML output (every tree node has a ref).
                    var nattrs: u32 = 0;
                    for (attrs.start..attrs.end) |k| {
                        const a = &c.ops[k];
                        // As the HTML output: a name that is not a name (D8, D15) goes, a hole too.
                        if (a.code >= STATIC and a.code <= BOOL and !names.isName(c.str(k, "a"))) {
                            tell("the attribute name", c.str(k, "a"));
                            continue;
                        }
                        if (a.code == MISPLACED) {
                            if (misplaced) |f| f(c.str(k, "a"), c.str(k, "b"));
                            continue;
                        } else if (a.code == STATIC) {
                            b.anim |= animBits(c.str(k, "a"), c.str(k, "b"));
                            try b.attrs.append(gpa, .{ .code = STATIC, .name = &a.a, .value = &a.b, .hole = NONE });
                        } else if (holeKind(a.code, false)) |hk| {
                            if (a.code == ATTR) b.anim |= animBits(c.str(k, "a"), null);
                            try b.attrs.append(gpa, .{ .code = a.code, .name = &a.a, .value = c.empty, .hole = @intCast(b.holes.items.len) });
                            try b.holes.append(gpa, .{ .kind = hk, .ref = r, .name = &a.a, .f = a.text, .attr = nattrs, .deps = c.sets(c.str(k, "b"), 0, true) });
                        } else continue;
                        nattrs += 1;
                    }
                    b.protos.items[r].attr_len = nattrs;
                }
                // Handlers of one event are one handler, at the place of its first one.
                for (attrs.start..attrs.end) |k| {
                    if (!isAct(c.ops[k].code)) continue;
                    const event = eventOf(c.str(k, "a"));
                    const seen = for (attrs.start..k) |j| {
                        if (isAct(c.ops[j].code) and std.mem.eql(u8, eventOf(c.str(j, "a")), event)) break true;
                    } else false;
                    if (seen) continue;
                    var h = Handler{ .ref = r, .event = &c.ops[k].a, .name = event, .off = @intCast(b.acts.items.len), .len = 0, .mode = 0 };
                    if (use_sets and !c.opaque_) {
                        // The writer tokens of its first act give the tasks that its acts
                        // start one writer list and the empty own set (X2b); else its
                        // replies and tasks write its scope. The event is no writer token.
                        const wl = c.writersOf(c.str(k, "a"), false);
                        if (wl != 0) h.reply = wl else if (c.scope.len > 0) h.reply = c.writeSet(c.underScope("", false));
                    }
                    var all: u8 = MODE_UP | MODE_QUIET | MODE_SHAPE;
                    var drop_self = true;
                    // The write set of the event: the paths of all its acts, one set.
                    var ws: u64 = 0;
                    for (k..attrs.end) |j| {
                        const ja = c.str(j, "a");
                        if (!isAct(c.ops[j].code) or !std.mem.eql(u8, eventOf(ja), event)) continue;
                        try b.acts.append(gpa, c.ops[j].act);
                        h.len += 1;
                        // Its write labels: the names after the event (`.writes(...)`), else the `b` of the op.
                        // Under a pair, a select (mode 3) writes the selection, an `on_list` (mode 1) the list.
                        const side: usize = switch (c.ops[j].code) {
                            ON + 3 => 1,
                            ON + 1 => 0,
                            else => 2,
                        };
                        if (use_sets) ws |= if (ja.len > event.len) c.labelsSet(ja[event.len + 1 ..]) else if (side < 2 and c.pair[side].len > 0) c.sideSets(c.str(j, "b"), side, NONE_AT, false) else c.sets(c.str(j, "b"), 0, false);
                        const m = modeOf(c.ops[j].code);
                        drop_self = drop_self and c.ops[j].n & 1 != 0;
                        h.prevent = h.prevent or c.ops[j].n & PREVENT_N != 0;
                        h.stop = h.stop or c.ops[j].n & STOP_N != 0;
                        if (opts.pointer) {
                            h.capture = h.capture or c.ops[j].n & CAPTURE_N != 0;
                            h.samples = h.samples or c.ops[j].n & SAMPLES_N != 0;
                            h.lock = h.lock or c.ops[j].n & LOCK_N != 0;
                            h.outside = h.outside or c.ops[j].n & OUTSIDE_N != 0;
                        }
                        h.mode |= m & MODE_UP;
                        all &= m;
                    }
                    if (use_sets) {
                        h.deps = c.writeSet(ws);
                        // Its edit set: the `=path` labels of its acts (a second pass: one set
                        // is made at a time).
                        ws = 0;
                        for (k..attrs.end) |j| {
                            const ja = c.str(j, "a");
                            if (isAct(c.ops[j].code) and ja.len > event.len and std.mem.eql(u8, eventOf(ja), event)) ws |= c.editsSet(ja[event.len + 1 ..]);
                        }
                        h.edits = c.writeSet(ws);
                        if (setIds(h.edits).len > 1) h.edits = 0;
                        h.arms = c.armTables(k, attrs.end, event);
                    }
                    // Select (shape) only when all are selects (shape) and all have the same origin (all up or none up).
                    const one_origin = (all & MODE_UP) == (h.mode & MODE_UP);
                    if (one_origin) h.mode |= all & (MODE_QUIET | MODE_SHAPE);
                    h.mode = selectMode(h.mode);
                    h.drop_self = drop_self;
                    try b.handlers.append(gpa, h);
                }
            }
            const n = c.ops[i].n;
            if (!html) {
                // Tree: void tags keep their children (a host prints none, as `View.render`).
                var cw = Walk{ .parent = r };
                for (0..n) |_| {
                    if (p.* >= c.ops.len) return error.OutOfMemory; // malformed: the host traps on it
                    try c.node(b, &cw, p);
                }
                return;
            }
            const own = nsOf(tag, b.ns);
            if (isVoid(own, tag)) {
                for (0..n) |_| c.skip(p);
                return;
            }
            try b.path.append(gpa, w.n);
            const was = .{ b.raw, b.raw_at, b.ns };
            b.raw = rawOf(own, tag);
            b.raw_at = b.html.items.len;
            b.ns = kidsNs(own, tag);
            var cw = Walk{};
            if (b.raw != .none and try c.rawGroup(b, &cw, p, n)) {} else for (0..n) |_| try c.node(b, &cw, p);
            b.raw, b.raw_at, b.ns = was;
            _ = b.path.pop();
            try b.html.appendSlice(gpa, "</");
            try b.html.appendSlice(gpa, tag);
            try b.html.append(gpa, '>');
        }

        /// HTML: the `n` children at `p.*` of a raw text element, docs/BOINK_SPECS.md "Raw text"
        /// (RX1). Text only: another child is refused (the host traps on the template). Two
        /// or more with a hole among them are one text node, as the HTML parser reads them:
        /// one anchor, and their holes on its ref, a group (`Hole.raw_n`) that the engine
        /// writes as one text, their texts in order. false: not a group, nothing read.
        fn rawGroup(c: *Self, b: *Builder, w: *Walk, p: *usize, n: u32) Allocator.Error!bool {
            var holes: u32 = 0;
            for (c.ops[p.*..][0..@min(n, c.ops.len - p.*)]) |*o| switch (o.code) {
                TEXT => {},
                TEXT_OF => holes += 1,
                else => {
                    tell("a child of the raw text element", strOf(&o.a));
                    return error.OutOfMemory;
                },
            };
            if (holes == 0 or n < 2 or n > std.math.maxInt(u8) or p.* + n > c.ops.len) return false;
            b.group_ref = try c.here(b, w);
            try anchor(c.gpa, b);
            b.group = @intCast(n);
            defer b.group = 0;
            for (0..n) |k| {
                b.group_at = @intCast(k);
                try c.node(b, w, p);
            }
            w.* = .{ .n = 1 };
            return true;
        }

        // The namespace of the place at hand (tree: no HTML is printed, so HTML).
        fn placeNs(b: *const Builder) Ns {
            return if (html) b.ns else .html;
        }

        fn tell(what: []const u8, name: []const u8) void {
            if (opts.debug) if (refused) |f| f(what, name, "");
        }

        /// An attribute op (10 to 15, 20 and up): it follows its element. Ops DERIVE (16) and
        /// AWAIT (17) are nodes, and LAZY (18) on a host with the lazy slot.
        fn isAttr(code: u8) bool {
            return code >= STATIC and code != DERIVE and code != AWAIT and (!opts.lazy or code != LAZY);
        }

        /// Only `on_select` (mode 3, up and quiet: the select mode) keeps the quiet bit:
        /// it writes the selection, by construction. Bit 2 alone means nothing (the labels
        /// say what a handler or task writes, docs/BOINK_WRITES.md 3.7; W7, C4c).
        fn selectMode(mode: u8) u8 {
            if (mode & MODE_UP != 0) return mode;
            return mode & ~MODE_QUIET;
        }

        fn isAct(code: u8) bool {
            return code >= ON and code <= ON + (MODE_UP | MODE_QUIET | MODE_SHAPE);
        }
    };
}

/// Escape text as Html.escape_text does, and `"` too for an attribute value.
fn escape(gpa: Allocator, out: *std.ArrayList(u8), t: []const u8, attr: bool) Allocator.Error!void {
    for (t) |ch| {
        switch (ch) {
            '&' => try out.appendSlice(gpa, "&amp;"),
            '<' => try out.appendSlice(gpa, "&lt;"),
            '>' => try out.appendSlice(gpa, "&gt;"),
            '"' => if (attr) try out.appendSlice(gpa, "&quot;") else try out.append(gpa, ch),
            else => try out.append(gpa, ch),
        }
    }
}

test {
    _ = @import("compile_html_test.zig");
    _ = @import("compile_tree_test.zig");
}
