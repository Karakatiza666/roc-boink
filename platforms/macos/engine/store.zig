//! Storage and picked files of the macOS engine adapter (steps M11 and M13; core
//! `Ctx.storage_get!` and the rest, `Io.call!` kinds 70 to 73 and 80 to 84, docs/gpu/DESIGN.md
//! 5.3). The engine keeps both; Swift performs only what needs AppKit or the defaults database.
//!
//! - **Storage**: two string maps, the local area (kept across starts) and the session area
//!   (this process). Swift loads the app's dictionary from UserDefaults into the local area
//!   before the start (`boink_engine_storage_put`) and writes each change back
//!   (`boink_host_storage_write`). The maps outlive `boink_engine_deinit`, so a spec's
//!   `reload` keeps the store.
//! - **Picked files**: a table of handles (at most `MAX_FILES` live, as upstream): a file
//!   button or a drop zone adds the files the user picked (`boink_engine_file_add`: a path),
//!   a test run adds the files of its spec's setup (`addBytes`: the contents). Reads and
//!   digests run here, on the main thread (deviation F1: upstream reads on a background
//!   queue). A save goes to Swift (`boink_host_save`, the save panel) and waits for
//!   `boink_engine_save_done`; in a test run a save is recorded (`saved`) and goes to its
//!   suggested name, and `BOINK_SAVE_DIR` writes it there too.
const std = @import("std");
const engine = @import("root.zig");

const gpa = engine.heap;

/// The most picked files the engine keeps; picks past it are refused (upstream's bound).
pub const MAX_FILES = 64;
/// A whole read of a larger file answers 8 (too large): read a range of it.
pub const MAX_READ: u64 = 256 * 1024 * 1024;

// libc, declared as workers.zig declares it (the library does not link libc by name).
// `open` takes no mode here: a read never creates.
extern fn open(path: [*:0]const u8, flags: c_int) c_int;
extern fn pread(fd: c_int, buf: [*]u8, n: usize, off: i64) isize;
extern fn close(fd: c_int) c_int;
extern fn getenv(name: [*:0]const u8) ?[*:0]u8;
extern fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*anyopaque;
extern fn fwrite(p: [*]const u8, size: usize, n: usize, f: *anyopaque) usize;
extern fn fclose(f: *anyopaque) c_int;

fn oom() noreturn {
    @import("tasks.zig").guard.fatal("store: out of memory");
}

// ---------------------------------------------------------------- storage

/// Swift: keep `value` under `key` in the app's defaults dictionary (`present` 0: remove it).
extern fn boink_host_storage_write(key: [*]const u8, key_len: usize, value: [*]const u8, value_len: usize, present: u32) void;

const Map = std.StringArrayHashMapUnmanaged([]u8);
var areas: [2]Map = .{ .empty, .empty };

fn areaOf(num: u64) *Map {
    return &areas[if (num == 1) 1 else 0];
}

/// Seed an entry with no write back (Swift's load at the start, a spec's `local-storage`).
pub fn put(num: u64, key: []const u8, value: []const u8) void {
    const m = areaOf(num);
    const v = gpa.dupe(u8, value) catch oom();
    if (m.getPtr(key)) |old| {
        gpa.free(old.*);
        old.* = v;
        return;
    }
    m.put(gpa, gpa.dupe(u8, key) catch oom(), v) catch oom();
}

pub fn get(num: u64, key: []const u8) ?[]const u8 {
    return areaOf(num).get(key);
}

/// Kind 71: set, and write a local entry back.
pub fn set(num: u64, key: []const u8, value: []const u8) void {
    put(num, key, value);
    if (num != 1) boink_host_storage_write(key.ptr, key.len, value.ptr, value.len, 1);
}

/// Kind 72.
pub fn remove(num: u64, key: []const u8) void {
    const m = areaOf(num);
    if (m.fetchSwapRemove(key)) |kv| {
        gpa.free(kv.key);
        gpa.free(kv.value);
    }
    if (num != 1) boink_host_storage_write(key.ptr, key.len, key.ptr, 0, 0);
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

/// Kind 73: the keys of an area, sorted, one per line. The caller frees it.
pub fn keysText(num: u64) []u8 {
    const m = areaOf(num);
    const ks = gpa.dupe([]const u8, m.keys()) catch oom();
    defer gpa.free(ks);
    std.mem.sort([]const u8, ks, {}, lessThan);
    var out: std.ArrayList(u8) = .empty;
    for (ks, 0..) |k, n| {
        if (n > 0) out.append(gpa, '\n') catch oom();
        out.appendSlice(gpa, k) catch oom();
    }
    return out.toOwnedSlice(gpa) catch oom();
}

// ---------------------------------------------------------------- picked files

/// A picked file: a path (picked by the user), or contents (a test run's setup).
pub const File = struct { id: u32, name: []u8, mime: []u8, size: u64, path: []u8, bytes: ?[]u8 };

var files: std.ArrayList(File) = .empty;
var next_id: u32 = 1;

fn add(name: []const u8, mime: []const u8, size: u64, path: []const u8, bytes: ?[]const u8) u32 {
    if (files.items.len >= MAX_FILES) return 0;
    const id = next_id;
    next_id += 1;
    files.append(gpa, .{
        .id = id,
        .name = gpa.dupe(u8, name) catch oom(),
        .mime = gpa.dupe(u8, mime) catch oom(),
        .size = size,
        .path = gpa.dupe(u8, path) catch oom(),
        .bytes = if (bytes) |b| (gpa.dupe(u8, b) catch oom()) else null,
    }) catch oom();
    return id;
}

/// A file the user picked (`boink_engine_file_add`): its handle, 0 when refused.
pub fn addPath(path: []const u8, name: []const u8, mime: []const u8, size: u64) u32 {
    return add(name, mime, size, path, null);
}

/// A file of a spec's setup (test runs): its handle, 0 when refused.
pub fn addBytes(name: []const u8, mime: []const u8, bytes: []const u8) u32 {
    return add(name, mime, bytes.len, "", bytes);
}

pub fn find(id: u64) ?*File {
    for (files.items) |*f| if (f.id == id) return f;
    return null;
}

fn free(f: File) void {
    gpa.free(f.name);
    gpa.free(f.mime);
    gpa.free(f.path);
    if (f.bytes) |b| gpa.free(b);
}

/// Kind 83.
pub fn release(id: u64) void {
    for (files.items, 0..) |f, n| if (f.id == id) {
        free(files.swapRemove(n));
        return;
    };
}

/// A fresh start (`boink_engine_deinit`): every handle goes; the numbers go on, so an old
/// handle answers 4.
pub fn dropFiles() void {
    for (files.items) |f| free(f);
    files.clearRetainingCapacity();
}

/// The bytes of a file, `len` bytes from `at` (`whole` false: a range). `error.Gone` for a
/// handle that went, `error.TooLarge` for a whole read over `MAX_READ`, else the failure's
/// name. The caller frees the bytes.
pub fn read(f: *const File, at: u64, len: u64, whole: bool) error{ TooLarge, Unreadable }![]u8 {
    if (whole and f.size > MAX_READ) return error.TooLarge;
    if (f.bytes) |b| {
        const from: usize = @intCast(@min(at, b.len));
        const n: usize = @intCast(@min(len, b.len - from));
        return gpa.dupe(u8, b[from .. from + n]) catch oom();
    }
    const path = gpa.dupeSentinel(u8, f.path, 0) catch oom();
    defer gpa.free(path);
    const fd = open(path, 0); // O_RDONLY
    if (fd < 0) return error.Unreadable;
    defer _ = close(fd);
    const n: usize = @intCast(@min(len, MAX_READ));
    const buf = gpa.alloc(u8, n) catch oom();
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
pub fn url(f: *const File) []u8 {
    if (f.bytes != null) return std.fmt.allocPrint(gpa, "file://<spec>/{s}", .{f.name}) catch oom();
    return std.fmt.allocPrint(gpa, "file://{s}", .{f.path}) catch oom();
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
var saves: std.ArrayList(Saved) = .empty;

/// A save in a test run: recorded under its suggested name (and written to `BOINK_SAVE_DIR`).
pub fn record(name: []const u8, bytes: []const u8) void {
    saves.append(gpa, .{ .name = gpa.dupe(u8, name) catch oom(), .bytes = gpa.dupe(u8, bytes) catch oom() }) catch oom();
    const dir = getenv("BOINK_SAVE_DIR") orelse return;
    if (std.mem.indexOfScalar(u8, name, '/') != null) return;
    const path = std.fmt.allocPrintSentinel(gpa, "{s}/{s}", .{ std.mem.span(dir), name }, 0) catch oom();
    defer gpa.free(path);
    const out = fopen(path, "wb") orelse return;
    _ = fwrite(bytes.ptr, 1, bytes.len, out);
    _ = fclose(out);
}

/// `expect-saved`: the last save to `name`, or null.
pub fn savedAs(name: []const u8) ?[]const u8 {
    var i = saves.items.len;
    while (i > 0) {
        i -= 1;
        if (std.mem.eql(u8, saves.items[i].name, name)) return saves.items[i].bytes;
    }
    return null;
}

/// The names saved so far, for a failed `expect-saved`. The caller frees it.
pub fn savedNames() []u8 {
    var out: std.ArrayList(u8) = .empty;
    for (saves.items, 0..) |s, n| {
        if (n > 0) out.appendSlice(gpa, ", ") catch oom();
        out.print(gpa, "\"{s}\"", .{s.name}) catch oom();
    }
    return out.toOwnedSlice(gpa) catch oom();
}
