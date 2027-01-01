//! Storage and picked files of a native host (core `Ctx.load!` and the rest, `Io.call!`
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
//!   caller's thread (macOS: the main thread, deviation F1). A folder the user picked is a
//!   handle of the same table (`addFolder`, design 0010). In a test run a save is recorded
//!   (`record`) under its suggested name, and `BOINK_SAVE_DIR` writes it there too.
//!
//! The unit tests at the end run in `zig build test-native` (build.zig, `hostlib-store`).
const std = @import("std");

/// The most picked files a store keeps; picks past it are refused (upstream's bound).
pub const MAX_FILES = 64;
/// A whole read of a larger file answers 8 (too large): read a range of it.
pub const MAX_READ: u64 = 256 * 1024 * 1024;

// libc, declared by name (the macOS library does not link libc by name). `open` takes no
// mode here: a read never creates. Windows: `winc` (the C runtime has no `pread`).
const is_windows = @import("builtin").os.tag == .windows;
const open = if (is_windows) winc.openRead else libc.open;
const pread = if (is_windows) winc.pread else libc.pread;
const close = if (is_windows) winc.close else libc.close;
const libc = struct {
    extern fn open(path: [*:0]const u8, flags: c_int) c_int;
    extern fn pread(fd: c_int, buf: [*]u8, n: usize, off: i64) isize;
    extern fn close(fd: c_int) c_int;
};
extern fn getenv(name: [*:0]const u8) ?[*:0]u8;
extern fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*anyopaque;
extern fn fwrite(p: [*]const u8, size: usize, n: usize, f: *anyopaque) usize;
extern fn fclose(f: *anyopaque) c_int;

/// The few file calls of the store and of `locks.zig` over kernel32 (Windows). An fd is the
/// handle's value: a kernel handle is significant in its low 32 bits (Win32 handles are shared
/// with 32-bit processes), so it fits a `c_int`.
pub const winc = struct {
    const win = std.os.windows;
    extern "kernel32" fn CreateFileW(path: [*:0]const u16, access: u32, share: u32, sa: ?*anyopaque, disposition: u32, flags: u32, template: ?win.HANDLE) callconv(.winapi) win.HANDLE;
    extern "kernel32" fn ReadFile(h: win.HANDLE, buf: [*]u8, len: u32, got: ?*u32, overlapped: ?*anyopaque) callconv(.winapi) win.BOOL;
    extern "kernel32" fn CloseHandle(h: win.HANDLE) callconv(.winapi) win.BOOL;
    extern "kernel32" fn CreateDirectoryW(path: [*:0]const u16, sa: ?*anyopaque) callconv(.winapi) win.BOOL;

    const Overlapped = extern struct { internal: usize = 0, internal_high: usize = 0, offset: u32, offset_high: u32, event: ?win.HANDLE = null };

    /// The last error of a failed `open` (`ERROR_SHARING_VIOLATION`: another open holds it).
    pub threadlocal var last_error: u32 = 0;
    pub const sharing_violation: u32 = 32;

    fn wide(path: [*:0]const u8, buf: *[4096]u16) ?[*:0]const u16 {
        const n = win.wtf8ToWtf16Le(buf[0 .. buf.len - 1], std.mem.span(path)) catch return null;
        buf[n] = 0;
        return buf[0..n :0].ptr;
    }

    /// Open for reading (shared), or with `exclusive` for reading and writing, made when
    /// missing, shared with no other open (a lock file). -1 on an error (`last_error`).
    pub fn openAs(path: [*:0]const u8, exclusive: bool) c_int {
        var buf: [4096]u16 = undefined;
        const w = wide(path, &buf) orelse return -1;
        const h = CreateFileW(w, if (exclusive) 0xC0000000 else 0x80000000, if (exclusive) 0 else 7, null, if (exclusive) 4 else 3, 0x80, null);
        if (h == win.INVALID_HANDLE_VALUE) {
            last_error = @intFromEnum(win.GetLastError());
            return -1;
        }
        return @truncate(@as(isize, @bitCast(@intFromPtr(h))));
    }

    pub fn openRead(path: [*:0]const u8, flags: c_int) c_int {
        _ = flags;
        return openAs(path, false);
    }

    fn handle(fd: c_int) win.HANDLE {
        return @ptrFromInt(@as(usize, @bitCast(@as(isize, fd))));
    }

    pub fn pread(fd: c_int, buf: [*]u8, n: usize, off: i64) isize {
        const o: u64 = @bitCast(off);
        var ov: Overlapped = .{ .offset = @truncate(o), .offset_high = @truncate(o >> 32) };
        var got: u32 = 0;
        if (!ReadFile(handle(fd), buf, @intCast(@min(n, 1 << 30)), &got, &ov).toBool()) {
            return if (@intFromEnum(win.GetLastError()) == 38) 0 else -1; // ERROR_HANDLE_EOF
        }
        return got;
    }

    pub fn close(fd: c_int) c_int {
        return if (CloseHandle(handle(fd)).toBool()) 0 else -1;
    }

    pub fn mkdir(path: [*:0]const u8, mode: c_uint) c_int {
        _ = mode;
        var buf: [4096]u16 = undefined;
        const w = wide(path, &buf) orelse return -1;
        return if (CreateDirectoryW(w, null).toBool()) 0 else -1;
    }
};

/// What a host gives its store.
pub const Hooks = struct {
    /// Every entry, handle and save is allocated here.
    gpa: std.mem.Allocator,
    /// A change of the local area (`num` 0): `value` the new value, null for a
    /// removal. The host keeps it (macOS: `boink_host_storage_write`).
    writeBack: *const fn (key: []const u8, value: ?[]const u8) void,
    /// Out of memory.
    fatal: *const fn (msg: []const u8) noreturn,
};

const Store = @This();

/// Exclusive sections (`io.exclusive!`, kinds 78 and 79; ST10): `hostlib/locks.zig`.
pub const Locks = @import("locks.zig");

test {
    _ = Locks;
}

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
    return &s.areas[if (num == 0) 0 else 1];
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
    if (num == 0) s.hooks.writeBack(key, value);
}

/// Kind 72.
pub fn remove(s: *Store, num: u64, key: []const u8) void {
    const gpa = s.hooks.gpa;
    const m = s.areaOf(num);
    if (m.fetchSwapRemove(key)) |kv| {
        gpa.free(kv.key);
        gpa.free(kv.value);
    }
    if (num == 0) s.hooks.writeBack(key, null);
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

/// ST9: make the local area equal `new_keys` with `new_values` (a file another process
/// wrote), with no write back, and put the keys whose value differs (added, changed, removed)
/// in `changed` in byte order. Each key is owned by the caller (`gpa` of the hooks).
pub fn adopt(s: *Store, new_keys: []const []const u8, new_values: []const []const u8, changed: *std.ArrayList([]u8)) void {
    const gpa = s.hooks.gpa;
    const m = s.areaOf(0);
    const first = changed.items.len;
    var gone: std.ArrayList([]u8) = .empty;
    defer gone.deinit(gpa);
    for (m.keys()) |k| {
        var kept = false;
        for (new_keys) |nk| if (std.mem.eql(u8, nk, k)) {
            kept = true;
            break;
        };
        if (!kept) gone.append(gpa, gpa.dupe(u8, k) catch s.oom()) catch s.oom();
    }
    for (new_keys, new_values) |k, v| {
        if (m.get(k)) |old| if (std.mem.eql(u8, old, v)) continue;
        s.put(0, k, v);
        changed.append(gpa, gpa.dupe(u8, k) catch s.oom()) catch s.oom();
    }
    for (gone.items) |k| {
        if (m.fetchSwapRemove(k)) |kv| {
            gpa.free(kv.key);
            gpa.free(kv.value);
        }
        changed.append(gpa, k) catch s.oom();
    }
    std.mem.sort([]u8, changed.items[first..], {}, struct {
        fn lt(_: void, a: []u8, b: []u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.lt);
}

// ---------------------------------------------------------------- picked files

/// A picked file or folder: a path (picked by the user), or contents (a test run's setup).
pub const File = struct { id: u32, name: []u8, mime: []u8, size: u64, path: []u8, bytes: ?[]u8, folder: bool = false };

/// The mime of a folder's handle.
pub const FOLDER_MIME = "inode/directory";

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

/// A folder, with the same bound as a file: its handle, 0 when refused.
pub fn addFolder(s: *Store, path: []const u8, name: []const u8) u32 {
    const id = s.add(name, FOLDER_MIME, 0, path, null);
    if (id != 0) s.files.items[s.files.items.len - 1].folder = true;
    return id;
}

/// The path that the calls in the folder `id` start from. It is valid until the handle goes.
pub fn folderPath(s: *Store, id: u64) error{ Gone, NotAFolder }![]const u8 {
    const f = s.find(id) orelse return error.Gone;
    if (!f.folder) return error.NotAFolder;
    return f.path;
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

/// Kind 83: false when there is no such handle (the host answers 4, as the web does).
pub fn release(s: *Store, id: u64) bool {
    for (s.files.items, 0..) |f, n| if (f.id == id) {
        s.freeFile(s.files.swapRemove(n));
        return true;
    };
    return false;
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

/// The bytes `digestFile` reads at a time.
pub const DIGEST_CHUNK: usize = 64 * 1024;

/// The `text` of kind 81: the algorithm, or `ALG\tSTART\tLEN` for `len` bytes of the file
/// from byte `start` (the part ends at the end of the file).
pub const DigestSpec = struct {
    alg: []const u8,
    start: u64 = 0,
    len: u64 = std.math.maxInt(u64),

    pub fn parse(text: []const u8) DigestSpec {
        var it = std.mem.splitScalar(u8, text, '\t');
        var spec: DigestSpec = .{ .alg = it.first() };
        if (it.next()) |start| {
            spec.start = std.fmt.parseInt(u64, start, 10) catch 0;
            spec.len = std.fmt.parseInt(u64, it.next() orelse "", 10) catch 0;
        }
        return spec;
    }
};

/// Kind 81: the hash of a file, or a part of it, as `text` says (`DigestSpec`), streamed in chunks of
/// `chunk` bytes (`DIGEST_CHUNK` in the host). It has no size bound and never holds the
/// whole file, as the web's digest of a Blob. `error.UnknownAlg`, or `error.Unreadable`
/// when the file cannot be opened or read.
pub fn digestFile(s: *Store, f: *const File, text: []const u8, chunk: usize, out: *[64]u8) error{ UnknownAlg, Unreadable }![]const u8 {
    const spec: DigestSpec = .parse(text);
    inline for (algorithms) |e| {
        if (std.ascii.eqlIgnoreCase(spec.alg, e[0])) {
            var h = e[1].init(.{});
            if (f.bytes) |b| {
                const from: usize = @intCast(@min(spec.start, b.len));
                h.update(b[from..][0..@intCast(@min(spec.len, b.len - from))]);
            } else {
                const gpa = s.hooks.gpa;
                const path = gpa.dupeSentinel(u8, f.path, 0) catch s.oom();
                defer gpa.free(path);
                const fd = open(path, 0); // O_RDONLY
                if (fd < 0) return error.Unreadable;
                defer _ = close(fd);
                const buf = gpa.alloc(u8, chunk) catch s.oom();
                defer gpa.free(buf);
                var at: u64 = spec.start;
                var left: u64 = spec.len;
                while (left > 0) {
                    const r = pread(fd, buf.ptr, @intCast(@min(buf.len, left)), std.math.cast(i64, at) orelse break);
                    if (r < 0) return error.Unreadable;
                    if (r == 0) break;
                    const n: usize = @intCast(r);
                    h.update(buf[0..n]);
                    at += n;
                    left -= n;
                }
            }
            h.final(out[0..e[1].digest_length]);
            return out[0..e[1].digest_length];
        }
    }
    return error.UnknownAlg;
}

/// Kind 84: `file://` and the path; a test run's file `file://<spec>/NAME`. The caller frees it.
pub fn url(s: *Store, f: *const File) []u8 {
    const gpa = s.hooks.gpa;
    if (f.bytes != null) return std.fmt.allocPrint(gpa, "file://<spec>/{s}", .{f.name}) catch s.oom();
    return std.fmt.allocPrint(gpa, "file://{s}", .{f.path}) catch s.oom();
}

const algorithms = .{
    .{ "SHA-1", std.crypto.hash.Sha1 },
    .{ "SHA-256", std.crypto.hash.sha2.Sha256 },
    .{ "SHA-384", std.crypto.hash.sha2.Sha384 },
    .{ "SHA-512", std.crypto.hash.sha2.Sha512 },
};

/// The hash of `bytes` by the algorithm named in `alg` (core `Ctx.Algorithm`), or null.
pub fn digest(alg: []const u8, bytes: []const u8, out: *[64]u8) ?[]const u8 {
    inline for (algorithms) |e| {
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
    // A `num` other than 0 is the session area, as on the web (MC7).
    try testing.expectEqualStrings("2", s.get(2, "y").?);
    try testing.expect(s.get(2, "a") == null);
    s.set(2, "w", "3");
    try testing.expectEqualStrings("3", s.get(1, "w").?);
    s.remove(2, "w");
    try testing.expectEqualStrings("b=b\na=a\nB=B\nab=ab\n_=_\nab removed\n", test_writes.items);
    // `put` seeds with no write back.
    s.put(0, "a", "seeded");
    try testing.expectEqualStrings("seeded", s.get(0, "a").?);
    try testing.expectEqualStrings("b=b\na=a\nB=B\nab=ab\n_=_\nab removed\n", test_writes.items);
}

test "adopt: the keys another process changed, no write back" {
    var s = testStore();
    defer s.deinit();
    defer test_writes.clearAndFree(testing.allocator);
    s.put(0, "a", "1");
    s.put(0, "b", "2");
    s.put(0, "same", "x");
    s.put(1, "tab", "t");
    var changed: std.ArrayList([]u8) = .empty;
    defer {
        for (changed.items) |k| testing.allocator.free(k);
        changed.deinit(testing.allocator);
    }
    s.adopt(&.{ "same", "c", "a" }, &.{ "x", "3", "9" }, &changed);
    try testing.expectEqual(@as(usize, 3), changed.items.len);
    try testing.expectEqualStrings("a", changed.items[0]);
    try testing.expectEqualStrings("b", changed.items[1]);
    try testing.expectEqualStrings("c", changed.items[2]);
    try testing.expectEqualStrings("9", s.get(0, "a").?);
    try testing.expect(s.get(0, "b") == null);
    try testing.expectEqualStrings("t", s.get(1, "tab").?);
    try testing.expectEqualStrings("", test_writes.items);
    // The same file again changes nothing.
    var more: std.ArrayList([]u8) = .empty;
    defer more.deinit(testing.allocator);
    s.adopt(&.{ "same", "c", "a" }, &.{ "x", "3", "9" }, &more);
    try testing.expectEqual(@as(usize, 0), more.items.len);
}

test "at most MAX_FILES live handles" {
    var s = testStore();
    defer s.deinit();
    for (0..MAX_FILES) |n| try testing.expectEqual(@as(u32, @intCast(n + 1)), s.addBytes("f", "", "x"));
    try testing.expectEqual(@as(u32, 0), s.addBytes("over", "", "x"));
    try testing.expectEqual(@as(u32, 0), s.addPath("/nowhere", "over", "", 1));
    try testing.expect(s.release(7));
    try testing.expect(s.find(7) == null);
    // MC7: a handle that is not there answers false (kind 83 answers 4).
    try testing.expect(!s.release(7));
    try testing.expect(!s.release(9999));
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

test "a folder handle: its path, its bound and its release" {
    var s = testStore();
    defer s.deinit();
    const file = s.addBytes("a", "", "a");
    const dir = s.addFolder("/home/u/photos", "photos");
    try testing.expectEqualStrings("/home/u/photos", try s.folderPath(dir));
    try testing.expectEqualStrings(FOLDER_MIME, s.find(dir).?.mime);
    try testing.expectError(error.NotAFolder, s.folderPath(file));
    try testing.expectError(error.Gone, s.folderPath(99));
    try testing.expect(s.release(dir));
    try testing.expectError(error.Gone, s.folderPath(dir));
    for (1..MAX_FILES) |_| try testing.expect(s.addFolder("/d", "d") != 0);
    try testing.expectEqual(@as(u32, 0), s.addFolder("/d", "d"));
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

test "digestFile of a range of a file, on disk and in memory" {
    var dir = testing.tmpDir(.{});
    defer dir.cleanup();
    const data = "0123456789abcdefghijklmnopqrstuvwxyz";
    try dir.dir.writeFile(testing.io, .{ .sub_path = "part.bin", .data = data });
    const path = try dir.dir.realPathFileAlloc(testing.io, "part.bin", testing.allocator);
    defer testing.allocator.free(path);
    var s = testStore();
    defer s.deinit();
    const on_disk = s.addPath(path, "part.bin", "", data.len);
    const in_memory = s.addBytes("part.bin", "", data);
    var got: [64]u8 = undefined;
    var want: [64]u8 = undefined;
    // Chunks of 3, so a part ends inside a chunk; the last case starts past the end.
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "SHA-256\t10\t20", data[10..30] },
        .{ "SHA-256\t30\t99", data[30..] },
        .{ "SHA-256\t99\t5", "" },
    };
    for ([_]u32{ on_disk, in_memory }) |id| for (cases) |c| {
        const h = try s.digestFile(s.find(id).?, c[0], 3, &got);
        try testing.expectEqualSlices(u8, digest("SHA-256", c[1], &want).?, h);
    };
}

test "digestFile streams in chunks and has no size bound (MC7)" {
    var dir = testing.tmpDir(.{});
    defer dir.cleanup();
    // 3 MiB and a few bytes, so the last chunk is short.
    const data = try testing.allocator.alloc(u8, 3 * 1024 * 1024 + 7);
    defer testing.allocator.free(data);
    for (data, 0..) |*b, n| b.* = @truncate(n *% 31 +% (n >> 8));
    try dir.dir.writeFile(testing.io, .{ .sub_path = "big.bin", .data = data });
    const path = try dir.dir.realPathFileAlloc(testing.io, "big.bin", testing.allocator);
    defer testing.allocator.free(path);

    // The store's allocator holds 64 KiB: a digest that reads the whole file would run out.
    var arena: [64 * 1024]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&arena);
    var s = Store.init(.{ .gpa = fba.allocator(), .writeBack = testWriteBack, .fatal = testFatal });
    defer s.deinit();
    // The declared size is over MAX_READ, and the digest still answers: no size bound.
    const f = s.find(s.addPath(path, "big.bin", "", MAX_READ + 1)).?;
    var want: [64]u8 = undefined;
    const w = digest("SHA-256", data, &want).?;
    var got: [64]u8 = undefined;
    const h = try s.digestFile(f, "sha-256", 4096, &got);
    try testing.expectEqualSlices(u8, w, h);
    const h1 = try s.digestFile(f, "SHA-256", 3, &got);
    try testing.expectEqualSlices(u8, w, h1);
    try testing.expectError(error.UnknownAlg, s.digestFile(f, "MD5", 4096, &got));
    const gone = s.find(s.addPath("/nonexistent/boink-store-test", "gone", "", 1)).?;
    try testing.expectError(error.Unreadable, s.digestFile(gone, "SHA-1", 4096, &got));
    // A test run's file (bytes in memory) hashes the same way.
    const b = s.find(s.addBytes("b", "", "hello world")).?;
    const hb = try s.digestFile(b, "SHA-1", 4096, &got);
    var want1: [64]u8 = undefined;
    try testing.expectEqualSlices(u8, digest("SHA-1", "hello world", &want1).?, hb);
}
