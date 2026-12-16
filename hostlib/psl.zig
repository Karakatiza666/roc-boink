//! The public-suffix lookup of the native hosts' cookie jars (F12): the Public Suffix List
//! (https://publicsuffix.org, MPL-2.0, `hostlib/psl/`) as a read-only radix tree of labels
//! (`psl_gen.zig` builds it at build time, minimizes it to a graph of shared states and packs
//! it in under 60 KB; its layout is described there). One implementation
//! for the Blitz host (the C function `boink_psl_suffix_len`, linked in the engine library) and
//! the DVUI host (`suffixLen`).
//!
//! The algorithm is the list's own (https://github.com/publicsuffix/list/wiki/Format): the
//! rule with the most labels prevails; an exception rule (`!www.ck`) prevails over every other
//! and names the host minus its first label; with no matching rule the rule is `*` (the last
//! label alone is the suffix). Hosts are lowercase ASCII (Punycode for an IDN), without a
//! trailing dot.
const std = @import("std");

const blob = @embedFile("psl_data");

const rule_flag: u8 = 1;
const wild_flag: u8 = 2;
const exc_flag: u8 = 4;

fn u16At(at: usize) usize {
    return std.mem.readInt(u16, blob[at..][0..2], .little);
}

fn u32At(at: usize) usize {
    return std.mem.readInt(u32, blob[at..][0..4], .little);
}

const label_count = u16At(0);
const block_count = u16At(2);
const pool_off = u32At(4);
const states_off = u32At(8);
const root_off = u32At(12);

/// A varint at `at.*`, which moves past it.
fn varint(at: *usize) usize {
    var v: usize = 0;
    var shift: u6 = 0;
    while (true) {
        const b = blob[at.*];
        at.* += 1;
        v |= @as(usize, b & 127) << shift;
        if (b < 128) return v;
        shift += 7;
    }
}

/// The number of the label `name` in the pool, if it is there: a binary search of the blocks'
/// first labels, then a scan of one block.
fn labelId(name: []const u8) ?usize {
    if (name.len == 0 or name.len > 63) return null;
    var buf: [64]u8 = undefined;
    // The last block whose first label is not after `name`.
    var lo: usize = 0;
    var hi: usize = block_count;
    while (hi - lo > 1) {
        const mid = (lo + hi) / 2;
        var at = pool_off + u16At(16 + 2 * mid);
        var len: usize = 0;
        entry(&at, &buf, &len);
        if (std.mem.order(u8, buf[0..len], name) == .gt) hi = mid else lo = mid;
    }
    var at = pool_off + u16At(16 + 2 * lo);
    var i = lo * 16;
    const end = @min(i + 16, label_count);
    var len: usize = 0;
    while (i < end) : (i += 1) {
        entry(&at, &buf, &len);
        if (std.mem.eql(u8, buf[0..len], name)) return i;
    }
    return null;
}

/// Read the pool entry at `at.*` into `buf`, which holds the label before it up to `len.*`.
fn entry(at: *usize, buf: *[64]u8, len: *usize) void {
    var shared: usize = blob[at.*] >> 4;
    var own: usize = blob[at.*] & 15;
    at.* += 1;
    if (shared == 15 or own == 15) {
        // 0xff: the two numbers follow in whole bytes.
        shared = blob[at.*];
        own = blob[at.* + 1];
        at.* += 2;
    }
    @memcpy(buf[shared..][0..own], blob[at.*..][0..own]);
    len.* = shared + own;
    at.* += own;
}

/// A state of the graph: its flags, and its edges (read from `edges_at`).
const State = struct { flags: u8, count: usize, edges_at: usize };

fn stateAt(off: usize) State {
    var at = states_off + off;
    const head = varint(&at);
    return .{ .flags = @intCast(head & 7), .count = head >> 3, .edges_at = at };
}

/// The plain rule leaf, which the edges leave implicit.
const leaf: State = .{ .flags = rule_flag, .count = 0, .edges_at = 0 };

/// The state that the edge of `state` named `id` leads to.
fn follow(state: State, id: usize) ?State {
    var at = state.edges_at;
    var cur: usize = 0;
    var first = true;
    var i: usize = 0;
    while (i < state.count) : (i += 1) {
        const w = varint(&at);
        cur = if (first) w >> 1 else cur + 1 + (w >> 1);
        first = false;
        const to: ?State = if (w & 1 == 0) leaf else stateAt(varint(&at));
        if (cur == id) return to;
        if (cur > id) return null;
    }
    return null;
}

/// The length in bytes of the public suffix at the end of `host` (at least its last label; the
/// whole host when it is a suffix itself). An empty `host` is 0.
pub fn suffixLen(host: []const u8) usize {
    if (host.len == 0) return 0;
    var cur = stateAt(root_off);
    var best: usize = 0; // bytes of the suffix so far
    var end = host.len;
    var first = true;
    while (true) {
        const start = if (std.mem.lastIndexOfScalar(u8, host[0..end], '.')) |i| i + 1 else 0;
        // A rule `*.P` matches one label more than P.
        if (cur.flags & wild_flag != 0) best = @max(best, host.len - start);
        if (first) best = host.len - start; // the default rule `*`
        first = false;
        const id = labelId(host[start..end]) orelse break;
        const c = follow(cur, id) orelse break;
        if (c.flags & exc_flag != 0) return host.len -| (end + 1);
        if (c.flags & rule_flag != 0) best = @max(best, host.len - start);
        if (start == 0) break;
        cur = c;
        end = start - 1;
    }
    return best;
}

/// Whether `host` is a public suffix itself (`co.uk`, `github.io`, `com`).
pub fn isPublicSuffix(host: []const u8) bool {
    return host.len != 0 and suffixLen(host) == host.len;
}

/// The C ABI for the Blitz host's Rust jar (`hostio/jar.rs`).
pub export fn boink_psl_suffix_len(host: [*]const u8, len: usize) usize {
    return suffixLen(host[0..len]);
}

// ---------------------------------------------------------------- tests

const vectors = @embedFile("psl/test_psl.txt");

/// The registrable domain (the suffix and one label more) of `host`, or null when `host` is a
/// suffix (or empty or has a leading dot), as the official vectors define it.
fn registrable(host: []const u8) ?[]const u8 {
    if (host.len == 0 or host[0] == '.') return null;
    const s = suffixLen(host);
    if (s >= host.len) return null;
    const before = host[0 .. host.len - s - 1];
    const start = if (std.mem.lastIndexOfScalar(u8, before, '.')) |i| i + 1 else 0;
    return host[start..];
}

test "the official test vectors (test_psl.txt)" {
    var lines = std.mem.splitScalar(u8, vectors, '\n');
    var checked: usize = 0;
    var skipped: usize = 0;
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (!std.mem.startsWith(u8, line, "checkPublicSuffix(")) continue;
        // checkPublicSuffix('input', 'expected' | null);
        const body = line["checkPublicSuffix(".len..];
        const comma = std.mem.indexOf(u8, body, ", ") orelse continue;
        const in_raw = body[0..comma];
        const out_raw = std.mem.trimEnd(u8, body[comma + 2 ..], ");");
        if (std.mem.eql(u8, in_raw, "null")) continue;
        const input = std.mem.trim(u8, in_raw, "'");
        // Unicode hosts are Punycode by the time a URL reaches a jar; their `xn--` twins run.
        if (for (input) |c| {
            if (c >= 0x80) break true;
        } else false) {
            skipped += 1;
            continue;
        }
        var buf: [256]u8 = undefined;
        const host = std.ascii.lowerString(&buf, input);
        const got = registrable(host);
        if (std.mem.eql(u8, out_raw, "null")) {
            try std.testing.expectEqual(@as(?[]const u8, null), got);
        } else {
            var obuf: [256]u8 = undefined;
            const want = std.ascii.lowerString(&obuf, std.mem.trim(u8, out_raw, "'"));
            try std.testing.expect(got != null);
            try std.testing.expectEqualStrings(want, got.?);
        }
        checked += 1;
    }
    try std.testing.expect(checked >= 65);
    try std.testing.expect(skipped <= 9);
}

test "wildcards, exceptions, private suffixes and the default rule" {
    try std.testing.expect(isPublicSuffix("co.uk"));
    try std.testing.expect(isPublicSuffix("github.io"));
    try std.testing.expect(isPublicSuffix("com"));
    try std.testing.expect(isPublicSuffix("anything.ck"));
    try std.testing.expect(!isPublicSuffix("www.ck"));
    try std.testing.expect(!isPublicSuffix("example.co.uk"));
    try std.testing.expect(!isPublicSuffix("example.com"));
    // An unlisted TLD is a suffix by the default rule.
    try std.testing.expect(isPublicSuffix("localhost"));
    try std.testing.expectEqual(@as(usize, 5), suffixLen("a.b.co.uk"));
}
