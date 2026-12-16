//! The public-suffix generator: `psl-gen LIST.dat OUT.bin` turns the Public Suffix List
//! (hostlib/psl/public_suffix_list.dat, both its ICANN and PRIVATE sections) into the read-only
//! trie that `psl.zig` embeds. Run by `zig build` (build.zig, `pslModule`) and by the Blitz
//! host's build.rs, so no generated blob is committed.
//!
//! The trie is a radix tree over the labels of a rule, from the right (`co.uk` is `uk`, then
//! `co`): rules share their right-hand labels as edges, and each label is stored once in a pool
//! (`blogspot` is the label of dozens of rules). A rule `*.ck` marks the node `ck` (WILD), a
//! rule `!www.ck` marks the node `ck > www` (EXC), and any other rule marks its own node
//! (RULE). Non-ASCII labels are stored as Punycode (`xn--...`), which is how a host reaches us
//! in a URL.
//!
//! Layout (little endian):
//!   u32 node count, u32 pool length,
//!   nodes, 8 bytes each, node 0 the root, the children of a node contiguous and sorted by label:
//!     u32 label offset (low 24 bits, into the pool) | label length << 24
//!     u16 index of the first child
//!     u16 child count (low 12 bits) | flags << 12 (1 RULE, 2 WILD, 4 EXC)
//!   the label pool.
const std = @import("std");

const Node = struct {
    label: []const u8,
    kids: std.ArrayList(*Node) = .empty,
    rule: bool = false,
    wild: bool = false,
    exc: bool = false,
    index: u32 = 0,
    first: u32 = 0,

    fn child(n: *Node, a: std.mem.Allocator, label: []const u8) !*Node {
        for (n.kids.items) |k| if (std.mem.eql(u8, k.label, label)) return k;
        const k = try a.create(Node);
        k.* = .{ .label = label };
        try n.kids.append(a, k);
        return k;
    }
};

fn lessLabel(_: void, x: *Node, y: *Node) bool {
    return std.mem.lessThan(u8, x.label, y.label);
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
        // Labels from the right.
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

    // Breadth first, so the children of a node are contiguous.
    var order: std.ArrayList(*Node) = .empty;
    try order.append(a, root);
    var at: usize = 0;
    while (at < order.items.len) : (at += 1) {
        const n = order.items[at];
        std.mem.sort(*Node, n.kids.items, {}, lessLabel);
        n.first = @intCast(order.items.len);
        for (n.kids.items) |k| try order.append(a, k);
    }
    if (order.items.len > 0xffff) return error.TooManyNodes;

    var pool: std.ArrayList(u8) = .empty;
    var seen: std.StringHashMap(u32) = .init(a);
    var out: std.ArrayList(u8) = .empty;
    try out.appendNTimes(a, 0, 8 + 8 * order.items.len);
    for (order.items, 0..) |n, i| {
        const off: u32 = if (seen.get(n.label)) |o| o else blk: {
            const o: u32 = @intCast(pool.items.len);
            try pool.appendSlice(a, n.label);
            try seen.put(n.label, o);
            break :blk o;
        };
        if (off >= 1 << 24 or n.label.len > 255 or n.kids.items.len >= 1 << 12) return error.TooBig;
        const flags: u16 = (if (n.rule) @as(u16, 1) else 0) | (if (n.wild) @as(u16, 2) else 0) | (if (n.exc) @as(u16, 4) else 0);
        const rec = out.items[8 + 8 * i ..][0..8];
        std.mem.writeInt(u32, rec[0..4], off | @as(u32, @intCast(n.label.len)) << 24, .little);
        std.mem.writeInt(u16, rec[4..6], @intCast(n.first), .little);
        std.mem.writeInt(u16, rec[6..8], @as(u16, @intCast(n.kids.items.len)) | flags << 12, .little);
    }
    std.mem.writeInt(u32, out.items[0..4], @intCast(order.items.len), .little);
    std.mem.writeInt(u32, out.items[4..8], @intCast(pool.items.len), .little);
    try out.appendSlice(a, pool.items);
    try cwd.writeFile(io, .{ .sub_path = args[2], .data = out.items });
    std.debug.print("psl-gen: {d} rules, {d} nodes, {d} B of labels, {d} B\n", .{ rules, order.items.len, pool.items.len, out.items.len });
    return 0;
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
