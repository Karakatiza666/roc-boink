//! Storage and picked files of a native host (core `Ctx.storage_get!` and the rest, `Io.call!`
//! kinds 70 to 73 and 80 to 84, docs/gpu/DESIGN.md 5.3). The macOS engine adapter keeps both
//! here (steps M11 and M13); the host performs only what needs the OS (a file dialog, the
//! store's backing file or database). A host makes one `Store` with its `Hooks`; hostlib's
//! root does not import this file, so the wasm hosts carry none of it.
//!
//! - **Storage**: two string maps, the local area (kept across starts) and the session area
//!   (this process). The host loads its saved local entries before the start (`put`), and
//!   `Hooks.writeBack` gets each change of the local area (macOS: `boink_host_storage_write`,
//!   UserDefaults). The maps outlive an engine's deinit, so a spec's `reload` keeps the store.
//! - **Picked files**: a table of handles (at most `MAX_FILES` live, as upstream): a file
//!   button or a drop zone adds the files the user picked (`addPath`), a test run adds the
//!   files of its spec's setup (`addBytes`: the contents). Reads and digests run on the
//!   caller's thread (macOS: the main thread, deviation F1). In a test run a save is recorded
//!   (`record`) under its suggested name, and `BOINK_SAVE_DIR` writes it there too.
//!
//! The unit tests at the end run in `zig build test-native` (build.zig, `hostlib-store`).
const std = @import("std");

/// The most picked files a store keeps; picks past it are refused (upstream's bound).
pub const MAX_FILES = 64;
/// A whole read of a larger file answers 8 (too large): read a range of it.
pub const MAX_READ: u64 = 256 * 1024 * 1024;

// libc, declared by name (the macOS library does not link libc by name). `open` takes no
// mode here: a read never creates.
extern fn open(path: [*:0]const u8, flags: c_int) c_int;
extern fn pread(fd: c_int, buf: [*]u8, n: usize, off: i64) isize;
extern fn close(fd: c_int) c_int;
extern fn getenv(name: [*:0]const u8) ?[*:0]u8;
extern fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*anyopaque;
extern fn fwrite(p: [*]const u8, size: usize, n: usize, f: *anyopaque) usize;
extern fn fclose(f: *anyopaque) c_int;

/// What a host gives its store.
pub const Hooks = struct {
    /// Every entry, handle and save is allocated here.
    gpa: std.mem.Allocator,
    /// A change of the local area (`num` other than 1): `value` the new value, null for a
    /// removal. The host keeps it (macOS: `boink_host_storage_write`).
    writeBack: *const fn (key: []const u8, value: ?[]const u8) void,
    /// Out of memory.
    fatal: *const fn (msg: []const u8) noreturn,
};

const Store = @This();

hooks: Hooks,
areas: [2]Map = .{ .empty, .empty },
files: std.ArrayList(File) = .empty,
next_id: u32 = 1,
saves: std.ArrayList(Saved) = .empty,

pub fn init(hooks: Hooks) Store {
    return .{ .hooks = hooks };
}

/// Frees every entry, handle and save (the unit tests; a host that ends).
pub fn deinit(s: *Store) void {
    const gpa = s.hooks.gpa;
    for (&s.areas) |*m| {
        var it = m.iterator();
        while (it.next()) |e| {
            gpa.free(e.key_ptr.*);
            gpa.free(e.value_ptr.*);
        }
        m.deinit(gpa);
    }
    s.dropFiles();
    s.files.deinit(gpa);
    for (s.saves.items) |v| {
        gpa.free(v.name);
        gpa.free(v.bytes);
    }
    s.saves.deinit(gpa);
    s.* = .init(s.hooks);
}

fn oom(s: *const Store) noreturn {
    s.hooks.fatal("store: out of memory");
}

// ---------------------------------------------------------------- storage

const Map = std.StringArrayHashMapUnmanaged([]u8);

fn areaOf(s: *Store, num: u64) *Map {
    return &s.areas[if (num == 1) 1 else 0];
}

/// Seed an entry with no write back (the host's load at the start, a spec's `local-storage`).
pub fn put(s: *Store, num: u64, key: []const u8, value: []const u8) void {
    const gpa = s.hooks.gpa;
    const m = s.areaOf(num);
    const v = gpa.dupe(u8, value) catch s.oom();
    if (m.getPtr(key)) |old| {
        gpa.free(old.*);
        old.* = v;
        return;
    }
    m.put(gpa, gpa.dupe(u8, key) catch s.oom(), v) catch s.oom();
}

pub fn get(s: *Store, num: u64, key: []const u8) ?[]const u8 {
    return s.areaOf(num).get(key);
}

/// Kind 71: set, and write a local entry back.
pub fn set(s: *Store, num: u64, key: []const u8, value: []const u8) void {
    s.put(num, key, value);
    if (num != 1) s.hooks.writeBack(key, value);
}

/// Kind 72.
pub fn remove(s: *Store, num: u64, key: []const u8) void {
    const gpa = s.hooks.gpa;
    const m = s.areaOf(num);
    if (m.fetchSwapRemove(key)) |kv| {
        gpa.free(kv.key);
        gpa.free(kv.value);
    }
    if (num != 1) s.hooks.writeBack(key, null);
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

/// Kind 73: the keys of an area in byte order, one per line. The caller frees it.
pub fn keysText(s: *Store, num: u64) []u8 {
    const gpa = s.hooks.gpa;
    const m = s.areaOf(num);
    const ks = gpa.dupe([]const u8, m.keys()) catch s.oom();
    defer gpa.free(ks);
    std.mem.sort([]const u8, ks, {}, lessThan);
    var out: std.ArrayList(u8) = .empty;
    for (ks, 0..) |k, n| {
        if (n > 0) out.append(gpa, '\n') catch s.oom();
        out.appendSlice(gpa, k) catch s.oom();
    }
    return out.toOwnedSlice(gpa) catch s.oom();
}

// ---------------------------------------------------------------- picked files

/// A picked file: a path (picked by the user), or contents (a test run's setup).
pub const File = struct { id: u32, name: []u8, mime: []u8, size: u64, path: []u8, bytes: ?[]u8 };

fn add(s: *Store, name: []const u8, mime: []const u8, size: u64, path: []const u8, bytes: ?[]const u8) u32 {
    if (s.files.items.len >= MAX_FILES) return 0;
    const gpa = s.hooks.gpa;
    const id = s.next_id;
    s.next_id += 1;
    s.files.append(gpa, .{
        .id = id,
        .name = gpa.dupe(u8, name) catch s.oom(),
        .mime = gpa.dupe(u8, mime) catch s.oom(),
        .size = size,
        .path = gpa.dupe(u8, path) catch s.oom(),
        .bytes = if (bytes) |b| (gpa.dupe(u8, b) catch s.oom()) else null,
    }) catch s.oom();
    return id;
}

/// A file the user picked: its handle, 0 when refused.
pub fn addPath(s: *Store, path: []const u8, name: []const u8, mime: []const u8, size: u64) u32 {
    return s.add(name, mime, size, path, null);
}

/// A file of a spec's setup (test runs): its handle, 0 when refused.
pub fn addBytes(s: *Store, name: []const u8, mime: []const u8, bytes: []const u8) u32 {
    return s.add(name, mime, bytes.len, "", bytes);
}

pub fn find(s: *Store, id: u64) ?*File {
    for (s.files.items) |*f| if (f.id == id) return f;
    return null;
}

fn freeFile(s: *Store, f: File) void {
    const gpa = s.hooks.gpa;
    gpa.free(f.name);
    gpa.free(f.mime);
    gpa.free(f.path);
    if (f.bytes) |b| gpa.free(b);
}

/// Kind 83.
pub fn release(s: *Store, id: u64) void {
    for (s.files.items, 0..) |f, n| if (f.id == id) {
        s.freeFile(s.files.swapRemove(n));
        return;
    };
}

/// A fresh start (the engine's deinit): every handle goes; the numbers go on, so an old
/// handle answers 4.
pub fn dropFiles(s: *Store) void {
    for (s.files.items) |f| s.freeFile(f);
    s.files.clearRetainingCapacity();
}

/// The bytes of a file, `len` bytes from `at` (`whole` false: a range). `error.TooLarge` for
/// a whole read over `MAX_READ`, `error.Unreadable` when the file cannot be opened or read.
/// The caller frees the bytes.
pub fn read(s: *Store, f: *const File, at: u64, len: u64, whole: bool) error{ TooLarge, Unreadable }![]u8 {
    const gpa = s.hooks.gpa;
    if (whole and f.size > MAX_READ) return error.TooLarge;
    if (f.bytes) |b| {
        const from: usize = @intCast(@min(at, b.len));
        const n: usize = @intCast(@min(len, b.len - from));
        return gpa.dupe(u8, b[from .. from + n]) catch s.oom();
    }
    const path = gpa.dupeSentinel(u8, f.path, 0) catch s.oom();
    defer gpa.free(path);
    const fd = open(path, 0); // O_RDONLY
    if (fd < 0) return error.Unreadable;
    defer _ = close(fd);
    const n: usize = @intCast(@min(len, MAX_READ));
    const buf = gpa.alloc(u8, n) catch s.oom();
    var got: usize = 0;
    while (got < n) {
        const r = pread(fd, buf.ptr + got, n - got, @intCast(at + got));
        if (r < 0) {
            gpa.free(buf);
            return error.Unreadable;
        }
        if (r == 0) break;
        got += @intCast(r);
    }
    return gpa.realloc(buf, got) catch buf[0..got];
}

/// Kind 84: `file://` and the path; a test run's file `file://<spec>/NAME`. The caller frees it.
pub fn url(s: *Store, f: *const File) []u8 {
    const gpa = s.hooks.gpa;
    if (f.bytes != null) return std.fmt.allocPrint(gpa, "file://<spec>/{s}", .{f.name}) catch s.oom();
    return std.fmt.allocPrint(gpa, "file://{s}", .{f.path}) catch s.oom();
}

/// The hash of `bytes` by the algorithm named in `alg` (core `Ctx.Algorithm`), or null.
pub fn digest(alg: []const u8, bytes: []const u8, out: *[64]u8) ?[]const u8 {
    const H = std.crypto.hash;
    inline for (.{
        .{ "SHA-1", H.Sha1 },
        .{ "SHA-256", H.sha2.Sha256 },
        .{ "SHA-384", H.sha2.Sha384 },
        .{ "SHA-512", H.sha2.Sha512 },
    }) |e| {
        if (std.ascii.eqlIgnoreCase(alg, e[0])) {
            e[1].hash(bytes, out[0..e[1].digest_length], .{});
            return out[0..e[1].digest_length];
        }
    }
    return null;
}

// ---------------------------------------------------------------- saves of a test run

const Saved = struct { name: []u8, bytes: []u8 };

/// A save in a test run: recorded under its suggested name (and written to `BOINK_SAVE_DIR`).
pub fn record(s: *Store, name: []const u8, bytes: []const u8) void {
    const gpa = s.hooks.gpa;
    s.saves.append(gpa, .{ .name = gpa.dupe(u8, name) catch s.oom(), .bytes = gpa.dupe(u8, bytes) catch s.oom() }) catch s.oom();
    const dir = getenv("BOINK_SAVE_DIR") orelse return;
    if (std.mem.indexOfScalar(u8, name, '/') != null) return;
    const path = std.fmt.allocPrintSentinel(gpa, "{s}/{s}", .{ std.mem.span(dir), name }, 0) catch s.oom();
    defer gpa.free(path);
    const out = fopen(path, "wb") orelse return;
    _ = fwrite(bytes.ptr, 1, bytes.len, out);
    _ = fclose(out);
}

/// `expect-saved`: the last save to `name`, or null.
pub fn savedAs(s: *Store, name: []const u8) ?[]const u8 {
    var i = s.saves.items.len;
    while (i > 0) {
        i -= 1;
        if (std.mem.eql(u8, s.saves.items[i].name, name)) return s.saves.items[i].bytes;
    }
    return null;
}

/// The names saved so far, for a failed `expect-saved`. The caller frees it.
pub fn savedNames(s: *Store) []u8 {
    const gpa = s.hooks.gpa;
    var out: std.ArrayList(u8) = .empty;
    for (s.saves.items, 0..) |v, n| {
        if (n > 0) out.appendSlice(gpa, ", ") catch s.oom();
        out.print(gpa, "\"{s}\"", .{v.name}) catch s.oom();
    }
    return out.toOwnedSlice(gpa) catch s.oom();
}

// ---------------------------------------------------------------- tests

const testing = std.testing;

/// The write-backs of a test store: `key=value` or `key removed`, one per line.
var test_writes: std.ArrayList(u8) = .empty;

fn testWriteBack(key: []const u8, value: ?[]const u8) void {
    if (value) |v|
        test_writes.print(testing.allocator, "{s}={s}\n", .{ key, v }) catch @panic("oom")
    else
        test_writes.print(testing.allocator, "{s} removed\n", .{key}) catch @panic("oom");
}

fn testFatal(msg: []const u8) noreturn {
    @panic(msg);
}

fn testStore() Store {
    return .init(.{ .gpa = testing.allocator, .writeBack = testWriteBack, .fatal = testFatal });
}

test "keys in byte order; only the local area writes back" {
    var s = testStore();
    defer s.deinit();
    defer test_writes.clearAndFree(testing.allocator);
    for ([_][]const u8{ "b", "a", "B", "ab", "_" }) |k| s.set(0, k, k);
    s.set(1, "z", "1");
    s.set(1, "y", "2");
    s.remove(0, "ab");
    s.remove(1, "z");
    const local = s.keysText(0);
    defer testing.allocator.free(local);
    try testing.expectEqualStrings("B\n_\na\nb", local);
    const session = s.keysText(1);
    defer testing.allocator.free(session);
    try testing.expectEqualStrings("y", session);
    // A `num` other than 1 is the local area.
    try testing.expectEqualStrings("a", s.get(2, "a").?);
    try testing.expectEqualStrings("b=b\na=a\nB=B\nab=ab\n_=_\nab removed\n", test_writes.items);
    // `put` seeds with no write back.
    s.put(0, "a", "seeded");
    try testing.expectEqualStrings("seeded", s.get(0, "a").?);
    try testing.expectEqualStrings("b=b\na=a\nB=B\nab=ab\n_=_\nab removed\n", test_writes.items);
}

test "at most MAX_FILES live handles" {
    var s = testStore();
    defer s.deinit();
    for (0..MAX_FILES) |n| try testing.expectEqual(@as(u32, @intCast(n + 1)), s.addBytes("f", "", "x"));
    try testing.expectEqual(@as(u32, 0), s.addBytes("over", "", "x"));
    try testing.expectEqual(@as(u32, 0), s.addPath("/nowhere", "over", "", 1));
    s.release(7);
    try testing.expect(s.find(7) == null);
    try testing.expectEqual(@as(u32, MAX_FILES + 1), s.addBytes("again", "", "x"));
}

test "a range read, of bytes and of a path" {
    var s = testStore();
    defer s.deinit();
    const id = s.addBytes("hello.txt", "text/plain", "hello world");
    const f = s.find(id).?;
    const mid = try s.read(f, 6, 5, false);
    defer testing.allocator.free(mid);
    try testing.expectEqualStrings("world", mid);
    const past = try s.read(f, 9, 100, false);
    defer testing.allocator.free(past);
    try testing.expectEqualStrings("ld", past);
    const whole = try s.read(f, 0, f.size, true);
    defer testing.allocator.free(whole);
    try testing.expectEqualStrings("hello world", whole);

    var dir = testing.tmpDir(.{});
    defer dir.cleanup();
    try dir.dir.writeFile(testing.io, .{ .sub_path = "data.bin", .data = "0123456789" });
    const path = try dir.dir.realPathFileAlloc(testing.io, "data.bin", testing.allocator);
    defer testing.allocator.free(path);
    const p = s.find(s.addPath(path, "data.bin", "", 10)).?;
    const range = try s.read(p, 3, 4, false);
    defer testing.allocator.free(range);
    try testing.expectEqualStrings("3456", range);
    const tail = try s.read(p, 8, 10, false);
    defer testing.allocator.free(tail);
    try testing.expectEqualStrings("89", tail);
    const u = s.url(p);
    defer testing.allocator.free(u);
    try testing.expect(std.mem.startsWith(u8, u, "file:///"));

    const big = s.find(s.addPath(path, "big", "", MAX_READ + 1)).?;
    try testing.expectError(error.TooLarge, s.read(big, 0, big.size, true));
    const gone = s.find(s.addPath("/nonexistent/boink-store-test", "gone", "", 1)).?;
    try testing.expectError(error.Unreadable, s.read(gone, 0, 1, false));
}

test "ids go on after dropFiles" {
    var s = testStore();
    defer s.deinit();
    try testing.expectEqual(@as(u32, 1), s.addBytes("a", "", "a"));
    try testing.expectEqual(@as(u32, 2), s.addBytes("b", "", "b"));
    s.set(1, "kept", "yes");
    s.dropFiles();
    try testing.expect(s.find(1) == null);
    try testing.expect(s.find(2) == null);
    try testing.expectEqual(@as(u32, 3), s.addBytes("c", "", "c"));
    try testing.expect(s.find(1) == null);
    // The store stays.
    try testing.expectEqualStrings("yes", s.get(1, "kept").?);
}
