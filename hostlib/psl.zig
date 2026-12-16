//! The public-suffix lookup of the native hosts' cookie jars (F12): the Public Suffix List
//! (https://publicsuffix.org, MPL-2.0, `hostlib/psl/`) as a read-only radix tree of labels
//! (`psl_gen.zig` builds it at build time; its layout is described there). One implementation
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

const rule_flag: u16 = 1;
const wild_flag: u16 = 2;
const exc_flag: u16 = 4;

const node_count = std.mem.readInt(u32, blob[0..4], .little);
const pool_len = std.mem.readInt(u32, blob[4..8], .little);

const Node = struct {
    label_off: u32,
    label_len: u8,
    first: u16,
    count: u16,
    flags: u16,
};

fn node(i: usize) Node {
    const r = blob[8 + 8 * i ..][0..8];
    const w = std.mem.readInt(u32, r[0..4], .little);
    const c = std.mem.readInt(u16, r[6..8], .little);
    return .{ .label_off = w & 0xff_ffff, .label_len = @intCast(w >> 24), .first = std.mem.readInt(u16, r[4..6], .little), .count = c & 0xfff, .flags = c >> 12 };
}

fn label(n: Node) []const u8 {
    const pool = blob[8 + 8 * node_count ..][0..pool_len];
    return pool[n.label_off..][0..n.label_len];
}

/// The child of `parent` named `name`, by binary search over its sorted children.
fn find(parent: Node, name: []const u8) ?Node {
    var lo: usize = 0;
    var hi: usize = parent.count;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        const c = node(parent.first + mid);
        switch (std.mem.order(u8, label(c), name)) {
            .eq => return c,
            .lt => lo = mid + 1,
            .gt => hi = mid,
        }
    }
    return null;
}

/// The length in bytes of the public suffix at the end of `host` (at least its last label; the
/// whole host when it is a suffix itself). An empty `host` is 0.
pub fn suffixLen(host: []const u8) usize {
    if (host.len == 0) return 0;
    // `end` is the end of the label being read, from the right.
    var cur = node(0);
    var best: usize = 0; // bytes of the suffix so far
    var end = host.len;
    var first = true;
    while (true) {
        const start = if (std.mem.lastIndexOfScalar(u8, host[0..end], '.')) |i| i + 1 else 0;
        // A rule `*.P` matches one label more than P.
        if (cur.flags & wild_flag != 0) best = @max(best, host.len - start);
        if (first) best = host.len - start; // the default rule `*`
        first = false;
        const c = find(cur, host[start..end]) orelse break;
        if (c.flags & exc_flag != 0) return if (end == host.len) host.len else host.len - end - 1;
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
