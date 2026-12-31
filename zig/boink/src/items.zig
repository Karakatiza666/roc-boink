//! The value of a module from its items (`plugin.Data.Items`): boink keeps the bytes of each item, so a change
//! compiles only the changed ones. main.zig `itemRows` reads and writes the files.
//!
//! A key is a hash of all texts that decide the bytes: the item, the parts that it needs, the head of the module,
//! the program, each module and package that these import, and the compiler. So an entry of the store is right for
//! as long as its key is asked for, and no entry is ever removed because it is old. Never the time or the size of
//! a text: an edit can keep both.
//!
//! The key of the parts together (`Keys.parts`) is in the store too, with no bytes. Without it a fault in a part
//! that no item needs stays unseen when all items are in the store.
//!
//! | The store | Then |
//! | --- | --- |
//! | is cut, changed or of another version | its checksum is wrong, and it counts as empty |
//! | is from another compiler, package or program | no key is the same |
//! | has more entries than `older_max` allows | those that were not used for the longest time go |
//!
//! `boink emit --live` alone uses this. A build does not.
const std = @import("std");
const pluginm = @import("plugin.zig");
const textm = @import("text.zig");
const Io = std.Io;
const Items = pluginm.Data.Items;
const Piece = Items.Piece;

pub const Hash = std.crypto.hash.Blake3;
pub const Key = [Hash.digest_length]u8;

/// With another form of the store or of the bytes of an item, change its number.
const store_head = "BITMSTORE1\n";
const file_head = "BITM1";
/// The store keeps so many entries that the newest value does not use, and as many as that value has. So an
/// undo, or a branch and back, compiles nothing.
const older_max = 1000;

/// A hash of texts, each with its length, so that no two lists of texts give the same bytes.
pub const Texts = struct {
    hash: Hash = .init(.{}),

    pub fn add(t: *Texts, bytes: []const u8) void {
        var n: [8]u8 = undefined;
        std.mem.writeInt(u64, &n, bytes.len, .little);
        t.hash.update(&n);
        t.hash.update(bytes);
    }

    pub fn key(t: Texts) Key {
        var out: Key = undefined;
        var copy = t.hash;
        copy.final(&out);
        return out;
    }
};

pub const Keys = struct {
    parts: Key,
    /// One for each item, in the order of the items.
    items: []const Key,

    /// `base`: the hash of the compiler, the packages, the imported modules and the program. Null: a number in
    /// `needs` is wrong.
    pub fn of(a: std.mem.Allocator, base: Texts, items: Items) !?Keys {
        var head = base;
        head.add(items.line_name);
        for (items.pieces) |p| if (p.kind == .always) head.add(p.text);
        var parts = head;
        for (items.pieces) |p| if (p.kind == .part) parts.add(p.text);
        var out: std.ArrayList(Key) = .empty;
        for (items.pieces) |p| if (p.kind == .item) {
            var own = head;
            own.add(p.text);
            for (p.needs) |n| {
                if (n >= items.pieces.len) return null;
                own.add(items.pieces[n].text);
            }
            try out.append(a, own.key());
        };
        // The name differs from all items: `parts` alone could be the key of an item with the same texts.
        parts.add("parts");
        return .{ .parts = parts.key(), .items = out.items };
    }
};

pub const Store = struct {
    entries: std.AutoArrayHashMapUnmanaged(Key, []const u8) = .empty,

    /// The entries of the file `text`, none when it is not whole.
    pub fn read(a: std.mem.Allocator, text: []const u8) !Store {
        var store: Store = .{};
        if (text.len < store_head.len + Hash.digest_length or !std.mem.startsWith(u8, text, store_head)) return store;
        const body = text[0 .. text.len - Hash.digest_length];
        var sum: Key = undefined;
        Hash.hash(body, &sum, .{});
        if (!std.mem.eql(u8, &sum, text[body.len..])) return store;
        var at: usize = store_head.len;
        while (at < body.len) {
            const bytes_at = at + Hash.digest_length + 4;
            if (bytes_at > body.len) return .{};
            const len = std.mem.readInt(u32, body[at + Hash.digest_length ..][0..4], .little);
            if (len > body.len - bytes_at) return .{};
            try store.entries.put(a, body[at..][0..Hash.digest_length].*, body[bytes_at..][0..len]);
            at = bytes_at + len;
        }
        return store;
    }

    /// The file: first the entries of `keys`, then the older ones.
    pub fn write(store: *const Store, a: std.mem.Allocator, keys: Keys) ![]const u8 {
        var kept: std.AutoArrayHashMapUnmanaged(Key, []const u8) = .empty;
        try kept.put(a, keys.parts, "");
        for (keys.items) |k| try kept.put(a, k, store.entries.get(k).?);
        const max = 2 * kept.count() + older_max;
        for (store.entries.keys(), store.entries.values()) |k, bytes| {
            if (kept.count() == max) break;
            try kept.put(a, k, bytes);
        }
        var out: std.ArrayList(u8) = .empty;
        try out.appendSlice(a, store_head);
        for (kept.keys(), kept.values()) |k, bytes| {
            try out.appendSlice(a, &k);
            try number(a, &out, bytes.len);
            try out.appendSlice(a, bytes);
        }
        var sum: Key = undefined;
        Hash.hash(out.items, &sum, .{});
        try out.appendSlice(a, &sum);
        return out.items;
    }
};

fn number(a: std.mem.Allocator, out: *std.ArrayList(u8), n: usize) !void {
    var bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &bytes, @intCast(n), .little);
    try out.appendSlice(a, &bytes);
}

/// The numbers of the items that `store` lacks. Of equal ones, only the first.
pub fn missing(a: std.mem.Allocator, store: Store, keys: Keys) ![]const usize {
    var asked: std.AutoHashMapUnmanaged(Key, void) = .empty;
    var out: std.ArrayList(usize) = .empty;
    for (keys.items, 0..) |k, i| {
        if (store.entries.contains(k) or (try asked.getOrPut(a, k)).found_existing) continue;
        try out.append(a, i);
    }
    return out.items;
}

/// The module with all parts and only these items (`missing`, in rising order).
pub fn module(a: std.mem.Allocator, items: Items, chosen: []const usize) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var number_of_item: usize = 0;
    var next: usize = 0;
    for (items.pieces) |p| {
        if (p.kind == .item) {
            defer number_of_item += 1;
            if (next == chosen.len or chosen[next] != number_of_item) continue;
            next += 1;
            const tabs = p.text[0 .. std.mem.indexOfNone(u8, p.text, "\t") orelse 0];
            try out.print(a, "{s}{s} = {d}\n", .{ tabs, items.line_name, p.line });
        }
        try out.appendSlice(a, p.text);
        try out.append(a, '\n');
    }
    return out.items;
}

/// The program that prints these items. Null: `program` has no place for their lines.
pub fn program(a: std.mem.Allocator, items: Items, text: []const u8, chosen: []const usize) !?[]const u8 {
    const word = items.spans_word;
    if (word.len == 0) return null;
    const at = std.mem.indexOf(u8, text, word) orelse return null;
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, text[0..at]);
    const all = try ofKind(a, items);
    for (chosen, 0..) |i, n| try out.print(a, "{s}{{ line: {d}, end: {d} }}", .{ if (n > 0) ", " else "", all[i].line, all[i].end });
    try out.appendSlice(a, text[at + word.len ..]);
    return out.items;
}

fn ofKind(a: std.mem.Allocator, items: Items) ![]const Piece {
    var out: std.ArrayList(Piece) = .empty;
    for (items.pieces) |p| if (p.kind == .item) try out.append(a, p);
    return out.items;
}

/// The bytes of `count` items that the program printed. Null: it printed something else.
pub fn printed(a: std.mem.Allocator, text: []const u8, count: usize) !?[]const []const u8 {
    const whole = std.mem.trim(u8, text, " \r\n");
    if (!std.mem.endsWith(u8, whole, ".")) return null;
    const body = whole[0 .. whole.len - 1];
    if (count == 0) return if (body.len == 0) &.{} else null;
    const out = try a.alloc([]const u8, count);
    var lines = std.mem.splitScalar(u8, body, '\n');
    for (out) |*bytes| {
        const digits = std.mem.trimEnd(u8, lines.next() orelse return null, "\r");
        if (digits.len == 0) return null;
        bytes.* = std.fmt.hexToBytes(try a.alloc(u8, digits.len / 2), digits) catch return null;
    }
    return if (lines.next() == null) out else null;
}

/// The file for the app: each item with its line. All of `keys` are in `store`.
pub fn joined(a: std.mem.Allocator, items: Items, store: Store, keys: Keys) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, file_head);
    try number(a, &out, keys.items.len);
    for (try ofKind(a, items), keys.items) |p, k| {
        const bytes = store.entries.get(k).?;
        try number(a, &out, @intCast(p.line));
        try number(a, &out, bytes.len);
        try out.appendSlice(a, bytes);
    }
    return out.items;
}

/// The hash of the content of the compiler. It has hundreds of MB, so the file `kept` has the hash with the size,
/// times and inode of the compiler, and only a change of one of them reads it again. A write of its content always sets the
/// change time (ctime), also when a tool sets the other time back. Null: there is no such file, or it is a script, which can start
/// any compiler.
pub fn compiler(a: std.mem.Allocator, io: Io, path: []const u8, kept: []const u8) !?[]const u8 {
    const cwd = Io.Dir.cwd();
    const st = cwd.statFile(io, path, .{}) catch return null;
    const stamp = try textm.print(a, "{s} {d} {d} {d} {d}\n", .{ path, st.size, st.mtime.nanoseconds, st.ctime.nanoseconds, st.inode });
    const had = cwd.readFileAlloc(io, kept, a, .limited(1 << 16)) catch "";
    const hex_len = 2 * Hash.digest_length;
    if (had.len == stamp.len + hex_len and std.mem.startsWith(u8, had, stamp)) return had[stamp.len..];
    const content = cwd.readFileAlloc(io, path, a, .limited(1 << 30)) catch return null;
    if (std.mem.startsWith(u8, content, "#!")) return null;
    var sum: Key = undefined;
    Hash.hash(content, &sum, .{});
    const hex = try a.dupe(u8, &std.fmt.bytesToHex(sum, .lower));
    cwd.writeFile(io, .{ .sub_path = kept, .data = try std.mem.concat(a, u8, &.{ stamp, hex }) }) catch {};
    return hex;
}

const test_items: Items = .{
    .program = "x [SPANS]",
    .spans_word = "SPANS",
    .line_name = "$l0",
    .pieces = &.{
        .{ .kind = .always, .text = "head {" },
        .{ .kind = .part, .text = "\thut = 1" },
        .{ .kind = .part, .text = "\tbox = 2" },
        .{ .kind = .item, .text = "\t\ta($l0)", .needs = &.{1}, .line = 8, .end = 9 },
        .{ .kind = .item, .text = "\t\tb($l0)", .line = 9, .end = 12 },
        .{ .kind = .item, .text = "\t\ta($l0)", .needs = &.{1}, .line = 12, .end = 13 },
        .{ .kind = .always, .text = "}" },
    },
};

fn keysWith(a: std.mem.Allocator, base: []const u8, at: usize, text: []const u8, needs: []const u32) !Keys {
    var pieces: [test_items.pieces.len]Piece = undefined;
    @memcpy(&pieces, test_items.pieces);
    pieces[at].text = text;
    pieces[at].needs = needs;
    var items = test_items;
    items.pieces = &pieces;
    var texts: Texts = .{};
    texts.add(base);
    return (try Keys.of(a, texts, items)).?;
}

test "Keys: which items a change renews" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const old = try keysWith(a, "base", 0, "head {", &.{});
    const Row = struct { base: []const u8 = "base", at: usize, text: []const u8, needs: []const u32 = &.{}, renews: [4]bool };
    // The items a, b, a again, and the parts together.
    for ([_]Row{
        .{ .at = 0, .text = "head {", .renews = .{ false, false, false, false } },
        .{ .at = 0, .text = "head  {", .renews = .{ true, true, true, true } },
        .{ .at = 1, .text = "\thut = 3", .renews = .{ true, false, true, true } },
        .{ .at = 2, .text = "\tbox = 3", .renews = .{ false, false, false, true } },
        .{ .at = 4, .text = "\t\tc($l0)", .renews = .{ false, true, false, false } },
        .{ .at = 4, .text = "\t\tb($l0)", .needs = &.{2}, .renews = .{ false, true, false, false } },
        .{ .base = "other", .at = 0, .text = "head {", .renews = .{ true, true, true, true } },
    }) |row| {
        const new = try keysWith(a, row.base, row.at, row.text, row.needs);
        for (old.items, new.items, row.renews[0..3]) |x, y, renews| try std.testing.expectEqual(renews, !std.mem.eql(u8, &x, &y));
        try std.testing.expectEqual(row.renews[3], !std.mem.eql(u8, &old.parts, &new.parts));
    }
    var wrong = test_items;
    wrong.pieces = &.{.{ .kind = .item, .needs = &.{1} }};
    try std.testing.expectEqual(null, try Keys.of(a, .{}, wrong));
}

test "module, program and joined: only the items that the store lacks" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const keys = (try Keys.of(a, .{}, test_items)).?;
    var store: Store = .{};
    const first = try missing(a, store, keys);
    try std.testing.expectEqualSlices(usize, &.{ 0, 1 }, first);
    try std.testing.expectEqualStrings("head {\n\thut = 1\n\tbox = 2\n\t\t$l0 = 8\n\t\ta($l0)\n\t\t$l0 = 9\n\t\tb($l0)\n}\n", try module(a, test_items, first));
    try std.testing.expectEqualStrings("x [{ line: 8, end: 9 }, { line: 9, end: 12 }]", (try program(a, test_items, test_items.program, first)).?);
    try std.testing.expectEqual(null, try program(a, test_items, "x []", first));
    try store.entries.put(a, keys.items[0], "AA");
    try std.testing.expectEqualSlices(usize, &.{1}, try missing(a, store, keys));
    try std.testing.expectEqualStrings("head {\n\thut = 1\n\tbox = 2\n\t\t$l0 = 9\n\t\tb($l0)\n}\n", try module(a, test_items, &.{1}));
    try store.entries.put(a, keys.items[1], "B");
    try std.testing.expectEqualStrings(
        "BITM1\x03\x00\x00\x00" ++ "\x08\x00\x00\x00\x02\x00\x00\x00AA" ++ "\x09\x00\x00\x00\x01\x00\x00\x00B" ++ "\x0c\x00\x00\x00\x02\x00\x00\x00AA",
        try joined(a, test_items, store, keys),
    );
}

test "printed: all lines or nothing" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = (try printed(a, "00ff\n1a.\n", 2)).?;
    try std.testing.expectEqualSlices(u8, &.{ 0, 255 }, got[0]);
    try std.testing.expectEqualSlices(u8, &.{26}, got[1]);
    try std.testing.expectEqual(@as(usize, 0), (try printed(a, ".\n", 0)).?.len);
    const Bad = struct { text: []const u8, count: usize };
    for ([_]Bad{
        .{ .text = "", .count = 0 },
        .{ .text = "", .count = 1 },
        .{ .text = ".", .count = 1 },
        .{ .text = "00.", .count = 0 },
        .{ .text = "00\n1a", .count = 2 },
        .{ .text = "00.", .count = 2 },
        .{ .text = "00\n1a\n2b.", .count = 2 },
        .{ .text = "00\n1.", .count = 2 },
        .{ .text = "00\n\n1a.", .count = 3 },
        .{ .text = "note\n1a.", .count = 2 },
    }) |bad| try std.testing.expectEqual(null, try printed(a, bad.text, bad.count));
}

test "Store: a cut or changed file is empty, and old entries go" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const keys = (try Keys.of(a, .{}, test_items)).?;
    var store: Store = .{};
    try store.entries.put(a, keys.items[1], "B");
    try store.entries.put(a, keys.items[0], "AA");
    const text = try store.write(a, keys);
    const again = try Store.read(a, text);
    try std.testing.expectEqual(@as(usize, 3), again.entries.count());
    try std.testing.expectEqualStrings("AA", again.entries.get(keys.items[0]).?);
    try std.testing.expectEqualStrings("", again.entries.get(keys.parts).?);
    for (0..text.len) |n| {
        try std.testing.expectEqual(@as(usize, 0), (try Store.read(a, text[0..n])).entries.count());
        const changed = try a.dupe(u8, text);
        changed[n] ^= 0x10;
        try std.testing.expectEqual(@as(usize, 0), (try Store.read(a, changed)).entries.count());
    }
    for (0..3000) |i| {
        var k: Key = @splat(0);
        std.mem.writeInt(u64, k[0..8], i, .little);
        try store.entries.put(a, k, "old");
    }
    try std.testing.expectEqual(@as(usize, 2 * 3 + older_max), (try Store.read(a, try store.write(a, keys))).entries.count());
}

test "compiler: its content, and no script" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try std.fs.path.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    const path = try std.fs.path.join(a, &.{ root, "roc" });
    const kept = try std.fs.path.join(a, &.{ root, "roc.id" });
    try std.testing.expectEqual(null, try compiler(a, io, path, kept));
    try tmp.dir.writeFile(io, .{ .sub_path = "roc", .data = "one" });
    const one = (try compiler(a, io, path, kept)).?;
    try std.testing.expectEqualStrings(one, (try compiler(a, io, path, kept)).?);
    // The same length.
    try tmp.dir.writeFile(io, .{ .sub_path = "roc", .data = "two" });
    try std.testing.expect(!std.mem.eql(u8, one, (try compiler(a, io, path, kept)).?));
    try tmp.dir.writeFile(io, .{ .sub_path = "roc", .data = "#!/bin/sh\n" });
    try std.testing.expectEqual(null, try compiler(a, io, path, kept));
}
