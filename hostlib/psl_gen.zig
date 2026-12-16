//! The public-suffix generator: `psl-gen LIST.dat OUT.bin` turns the Public Suffix List
//! (hostlib/psl/public_suffix_list.dat, both its ICANN and PRIVATE sections) into the compact
//! read-only table that `psl.zig` embeds. Run by `zig build` (build.zig, `pslModule`) and by the
//! Blitz host's build.rs, so no generated blob is committed.
//!
//! The rules form a radix tree over their labels from the right (`co.uk` is `uk`, then `co`):
//! rules share their right-hand labels. Then the tree is minimized as a DAFSA, a graph in which
//! equal subtrees are one state (every plain `.com`-style leaf is the same state), and its edges
//! are stored as small numbers:
//!
//! - A rule `*.ck` marks the state of `ck` WILD, a rule `!www.ck` marks the state `ck > www` EXC,
//!   any other rule marks its own state RULE. Non-ASCII labels are stored as Punycode (`xn--...`),
//!   which is how a host reaches us in a URL.
//! - Every distinct label is stored once, sorted, front coded in blocks of 16 (a label is the
//!   bytes it shares with the one before it, then its own bytes): that is the label pool, and
//!   an edge names its label by its number.
//! - A state is a varint `edges << 3 | flags` and its edges in label order, each a varint
//!   `(label number minus the previous edge's, minus one) << 1 | has_target`, then, only
//!   when the target is not the plain RULE leaf, the varint byte offset of the target state. States
//!   are laid out by how many edges lead to them, so the common ones have one-byte offsets.
//!
//! Layout (little endian):
//!   u16 label count, u16 block count, u32 pool offset, u32 states offset, u32 root state offset
//!   (in the states), u16 per block: the offset of its first label in the pool,
//!   the pool: per label a byte `shared << 4 | own` (both under 15; 0xff: then two bytes
//!   `shared`, `own`), then its own bytes,
//!   the states.
const std = @import("std");

const Node = struct {
    label: []const u8,
    kids: std.ArrayList(*Node) = .empty,
    rule: bool = false,
    wild: bool = false,
    exc: bool = false,
    /// The DAFSA state that this node is, set by `minimize`.
    state: u32 = 0,

    fn child(n: *Node, a: std.mem.Allocator, label: []const u8) !*Node {
        for (n.kids.items) |k| if (std.mem.eql(u8, k.label, label)) return k;
        const k = try a.create(Node);
        k.* = .{ .label = label };
        try n.kids.append(a, k);
        return k;
    }

    fn flags(n: *const Node) u8 {
        return (if (n.rule) @as(u8, 1) else 0) | (if (n.wild) @as(u8, 2) else 0) | (if (n.exc) @as(u8, 4) else 0);
    }
};

fn lessLabel(_: void, x: *Node, y: *Node) bool {
    return std.mem.lessThan(u8, x.label, y.label);
}

fn lessStr(_: void, x: []const u8, y: []const u8) bool {
    return std.mem.lessThan(u8, x, y);
}

const Edge = struct { label: u32, target: u32 };
const State = struct { flags: u8, edges: []Edge, indegree: u32 = 0, offset: u32 = 0 };

fn varintLen(x: u64) usize {
    var n: usize = 1;
    var v = x;
    while (v >= 128) : (v >>= 7) n += 1;
    return n;
}

fn putVarint(out: *std.ArrayList(u8), a: std.mem.Allocator, x: u64) !void {
    var v = x;
    while (v >= 128) : (v >>= 7) try out.append(a, @as(u8, @intCast(v & 127)) | 128);
    try out.append(a, @intCast(v));
}

pub fn main(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(a);
    if (args.len != 3) {
        std.debug.print("usage: psl-gen LIST.dat OUT.bin\n", .{});
        return 2;
    }
    const cwd = std.Io.Dir.cwd();
    const text = try cwd.readFileAlloc(io, args[1], a, .limited(8 << 20));
    const root = try a.create(Node);
    root.* = .{ .label = "" };
    var rules: usize = 0;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        // A rule is the first word of a line; `//` starts a comment line.
        var line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or std.mem.startsWith(u8, line, "//")) continue;
        if (std.mem.indexOfAny(u8, line, " \t")) |i| line = line[0..i];
        const exc = line[0] == '!';
        if (exc) line = line[1..];
        const wild = std.mem.startsWith(u8, line, "*.");
        if (wild) line = line[2..];
        var labels: std.ArrayList([]const u8) = .empty;
        var parts = std.mem.splitScalar(u8, line, '.');
        while (parts.next()) |p| try labels.append(a, try asciiLabel(a, p));
        var n = root;
        var k = labels.items.len;
        while (k > 0) {
            k -= 1;
            n = try n.child(a, labels.items[k]);
        }
        if (exc) n.exc = true else if (wild) n.wild = true else n.rule = true;
        rules += 1;
    }

    // The label pool: every distinct label, sorted.
    var seen: std.StringHashMap(void) = .init(a);
    var all: std.ArrayList([]const u8) = .empty;
    var stack: std.ArrayList(*Node) = .empty;
    try stack.append(a, root);
    while (stack.pop()) |n| for (n.kids.items) |k| {
        if (!(try seen.getOrPut(k.label)).found_existing) try all.append(a, k.label);
        try stack.append(a, k);
    };
    std.mem.sort([]const u8, all.items, {}, lessStr);
    var label_id: std.StringHashMap(u32) = .init(a);
    for (all.items, 0..) |l, i| try label_id.put(l, @intCast(i));

    // Minimize: a node is the state of its flags and its edges (label, target state).
    var states: std.ArrayList(State) = .empty;
    var by_key: std.StringHashMap(u32) = .init(a);
    try minimize(a, root, &states, &by_key, &label_id);
    for (states.items) |s| for (s.edges) |e| {
        states.items[e.target].indegree += 1;
    };
    // The plain RULE leaf is implicit; the others are found by their offset.
    var leaf: ?u32 = null;
    for (states.items, 0..) |s, i| if (s.flags == 1 and s.edges.len == 0) {
        leaf = @intCast(i);
    };
    // Layout: the states with the most edges leading to them first.
    var order: std.ArrayList(u32) = .empty;
    for (states.items, 0..) |s, i| if (leaf == null or i != leaf.?) {
        _ = s;
        try order.append(a, @intCast(i));
    };
    const Ctx = struct {
        s: []State,
        fn less(c: @This(), x: u32, y: u32) bool {
            if (c.s[x].indegree != c.s[y].indegree) return c.s[x].indegree > c.s[y].indegree;
            return x < y;
        }
    };
    std.mem.sort(u32, order.items, Ctx{ .s = states.items }, Ctx.less);
    var total: usize = 0;
    var pass: usize = 0;
    while (pass < 16) : (pass += 1) {
        var pos: usize = 0;
        for (order.items) |si| {
            const s = &states.items[si];
            s.offset = @intCast(pos);
            pos += varintLen(@as(u64, s.edges.len) << 3 | s.flags);
            var prev: i64 = -1;
            for (s.edges) |e| {
                const d: u64 = @intCast(@as(i64, e.label) - prev - 1);
                prev = e.label;
                if (leaf != null and e.target == leaf.?) {
                    pos += varintLen(d << 1);
                } else pos += varintLen(d << 1 | 1) + varintLen(states.items[e.target].offset);
            }
        }
        if (pos == total) break;
        total = pos;
    }
    var st: std.ArrayList(u8) = .empty;
    for (order.items) |si| {
        const s = states.items[si];
        std.debug.assert(st.items.len == s.offset);
        try putVarint(&st, a, @as(u64, s.edges.len) << 3 | s.flags);
        var prev: i64 = -1;
        for (s.edges) |e| {
            const d: u64 = @intCast(@as(i64, e.label) - prev - 1);
            prev = e.label;
            if (leaf != null and e.target == leaf.?) {
                try putVarint(&st, a, d << 1);
            } else {
                try putVarint(&st, a, d << 1 | 1);
                try putVarint(&st, a, states.items[e.target].offset);
            }
        }
    }

    // The pool, front coded in blocks of 16.
    var pool: std.ArrayList(u8) = .empty;
    var blocks: std.ArrayList(u16) = .empty;
    var prev_label: []const u8 = "";
    for (all.items, 0..) |l, i| {
        if (i % 16 == 0) {
            try blocks.append(a, @intCast(pool.items.len));
            prev_label = "";
        }
        var shared: usize = 0;
        while (shared < prev_label.len and shared < l.len and prev_label[shared] == l[shared]) shared += 1;
        const own = l.len - shared;
        if (shared < 15 and own < 15) {
            try pool.append(a, @intCast(shared << 4 | own));
        } else {
            try pool.appendSlice(a, &.{ 0xff, @intCast(shared), @intCast(own) });
        }
        try pool.appendSlice(a, l[shared..]);
        prev_label = l;
    }
    if (pool.items.len > 0xffff or all.items.len > 0xffff) return error.TooBig;

    const head = 16 + 2 * blocks.items.len;
    var out: std.ArrayList(u8) = .empty;
    try out.appendNTimes(a, 0, head);
    std.mem.writeInt(u16, out.items[0..2], @intCast(all.items.len), .little);
    std.mem.writeInt(u16, out.items[2..4], @intCast(blocks.items.len), .little);
    std.mem.writeInt(u32, out.items[4..8], @intCast(head), .little);
    std.mem.writeInt(u32, out.items[8..12], @intCast(head + pool.items.len), .little);
    const root_state = states.items[root.state];
    std.mem.writeInt(u32, out.items[12..16], root_state.offset, .little);
    for (blocks.items, 0..) |b, i| std.mem.writeInt(u16, out.items[16 + 2 * i ..][0..2], b, .little);
    try out.appendSlice(a, pool.items);
    try out.appendSlice(a, st.items);
    try cwd.writeFile(io, .{ .sub_path = args[2], .data = out.items });
    std.debug.print("psl-gen: {d} rules, {d} labels ({d} B of pool), {d} states, {d} B of states, {d} B\n", .{ rules, all.items.len, pool.items.len, states.items.len, st.items.len, out.items.len });
    return 0;
}

/// The state of `n` (its children first); equal flags and edges give the same state.
fn minimize(a: std.mem.Allocator, n: *Node, states: *std.ArrayList(State), by_key: *std.StringHashMap(u32), label_id: *std.StringHashMap(u32)) !void {
    std.mem.sort(*Node, n.kids.items, {}, lessLabel);
    var key: std.ArrayList(u8) = .empty;
    try key.append(a, n.flags());
    var edges: std.ArrayList(Edge) = .empty;
    for (n.kids.items) |k| {
        try minimize(a, k, states, by_key, label_id);
        const lid = label_id.get(k.label).?;
        try edges.append(a, .{ .label = lid, .target = k.state });
        try key.print(a, ",{d}:{d}", .{ lid, k.state });
    }
    const got = try by_key.getOrPut(key.items);
    if (!got.found_existing) {
        got.value_ptr.* = @intCast(states.items.len);
        try states.append(a, .{ .flags = n.flags(), .edges = edges.items });
    }
    n.state = got.value_ptr.*;
}

/// A label as it appears in a URL's host: lowercase ASCII, or `xn--` and its Punycode.
fn asciiLabel(a: std.mem.Allocator, label: []const u8) ![]const u8 {
    var ascii = true;
    for (label) |c| if (c >= 0x80) {
        ascii = false;
    };
    if (ascii) return std.ascii.allocLowerString(a, label);
    var cps: std.ArrayList(u32) = .empty;
    var it = (try std.unicode.Utf8View.init(label)).iterator();
    while (it.nextCodepoint()) |cp| try cps.append(a, cp);
    return punycode(a, cps.items);
}

/// RFC 3492 section 6.3, with the `xn--` prefix.
fn punycode(a: std.mem.Allocator, input: []const u32) ![]const u8 {
    const base: u32 = 36;
    const tmin: u32 = 1;
    const tmax: u32 = 26;
    const skew: u32 = 38;
    const damp: u32 = 700;
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "xn--");
    var b: u32 = 0;
    for (input) |c| if (c < 0x80) {
        try out.append(a, std.ascii.toLower(@intCast(c)));
        b += 1;
    };
    if (b > 0) try out.append(a, '-');
    var n: u32 = 128;
    var delta: u32 = 0;
    var bias: u32 = 72;
    var h: u32 = b;
    while (h < input.len) {
        var m: u32 = std.math.maxInt(u32);
        for (input) |c| if (c >= n and c < m) {
            m = c;
        };
        delta += (m - n) * (h + 1);
        n = m;
        for (input) |c| {
            if (c < n) delta += 1;
            if (c == n) {
                var q = delta;
                var k: u32 = base;
                while (true) : (k += base) {
                    const t = if (k <= bias) tmin else if (k >= bias + tmax) tmax else k - bias;
                    if (q < t) break;
                    try out.append(a, digit(t + (q - t) % (base - t)));
                    q = (q - t) / (base - t);
                }
                try out.append(a, digit(q));
                // bias adaptation
                var d = if (h == b) delta / damp else delta / 2;
                d += d / (h + 1);
                var kk: u32 = 0;
                while (d > ((base - tmin) * tmax) / 2) : (kk += base) d /= base - tmin;
                bias = kk + (base - tmin + 1) * d / (d + skew);
                delta = 0;
                h += 1;
            }
        }
        delta += 1;
        n += 1;
    }
    return out.items;
}

fn digit(d: u32) u8 {
    return @intCast(if (d < 26) 'a' + d else '0' + (d - 26));
}
