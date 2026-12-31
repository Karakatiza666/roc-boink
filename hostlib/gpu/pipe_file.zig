//! The pipeline cache of the driver in a file, so that only the first start of an app compiles its
//! pipelines. wgpu-native has such a cache for Vulkan only: Android and Linux.
//!
//! | Bytes | Content of `gpu-pipelines` |
//! | --- | --- |
//! | 8 | `BOINKPC1` |
//! | 8 | the key: driver, device, wgpu-native and app |
//! | 4 | CRC-32 of the rest |
//! | | the data of `wgpuPipelineCacheGetData`, which has a header of wgpu and one of the driver |
//!
//! | Time | File |
//! | --- | --- |
//! | open | `gpu-pipelines` gets the name `gpu-pipelines.used`, and is read |
//! | 1 s after the last new pipeline | the saver thread writes the new data, or gives the old file its name back |
//! | a crash of the driver between them | no `gpu-pipelines`: the next start makes a new one |
const std = @import("std");
const builtin = @import("builtin");
const gpu = @import("gpu.zig");

pub const on = builtin.os.tag == .linux;
/// A cache over this size is not kept.
pub const most = 16 << 20;
pub const file_name = "gpu-pipelines";
const magic = "BOINKPC1";
const header = magic.len + 8 + 4;

pub const File = struct {
    gpa: std.mem.Allocator,
    folder: []const u8,
    key: u64,
    /// The checksum of the data that was read.
    had: ?u32 = null,

    const Name = enum { kept, used, new };

    fn path(f: *const File, buf: []u8, name: Name) ?[*:0]const u8 {
        const end = switch (name) {
            .kept => "",
            .used => ".used",
            .new => ".new",
        };
        return (std.fmt.bufPrintSentinel(buf, "{s}/" ++ file_name ++ "{s}", .{ f.folder, end }, 0) catch return null).ptr;
    }

    fn move(f: *const File, from: Name, to: Name) bool {
        var a: [1024]u8 = undefined;
        var b: [1024]u8 = undefined;
        return std.c.rename(f.path(&a, from) orelse return false, f.path(&b, to) orelse return false) == 0;
    }

    fn drop(f: *const File, name: Name) void {
        var buf: [1024]u8 = undefined;
        _ = std.c.unlink(f.path(&buf, name) orelse return);
    }

    /// The data, for the caller to free. Null: no file, or one that is broken or has another key.
    pub fn read(f: *File) ?[]u8 {
        if (comptime !on) return null;
        f.drop(.used);
        if (!f.move(.kept, .used)) return null;
        const bytes = f.readAll() orelse return null;
        defer f.gpa.free(bytes);
        if (bytes.len <= header or !std.mem.eql(u8, bytes[0..magic.len], magic)) return null;
        if (std.mem.readInt(u64, bytes[magic.len..][0..8], .little) != f.key) return null;
        const sum = std.mem.readInt(u32, bytes[magic.len + 8 ..][0..4], .little);
        const data = bytes[header..];
        if (std.hash.Crc32.hash(data) != sum) return null;
        const out = f.gpa.dupe(u8, data) catch return null;
        f.had = sum;
        return out;
    }

    fn readAll(f: *File) ?[]u8 {
        var buf: [1024]u8 = undefined;
        const fd = std.c.open(f.path(&buf, .used) orelse return null, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
        if (fd < 0) return null;
        defer _ = std.c.close(fd);
        const end = std.c.lseek(fd, 0, std.c.SEEK.END);
        if (end <= 0 or end > most + header) return null;
        const out = f.gpa.alloc(u8, @intCast(end)) catch return null;
        var n: usize = 0;
        while (n < out.len) {
            const got = std.c.pread(fd, out[n..].ptr, out.len - n, @intCast(n));
            if (got <= 0) {
                f.gpa.free(out);
                return null;
            }
            n += @intCast(got);
        }
        return out;
    }

    /// A run that made no pipeline.
    pub fn giveBack(f: *const File) void {
        if (comptime !on) return;
        if (f.had != null) _ = f.move(.used, .kept);
    }

    /// The new data of the cache. A failed write leaves the file as it was.
    pub fn write(f: *File, data: []const u8) void {
        if (comptime !on) return;
        defer f.drop(.used);
        if (data.len == 0 or data.len > most) return f.drop(.kept);
        const sum = std.hash.Crc32.hash(data);
        if (f.had == sum and f.move(.used, .kept)) return;
        var head: [header]u8 = undefined;
        @memcpy(head[0..magic.len], magic);
        std.mem.writeInt(u64, head[magic.len..][0..8], f.key, .little);
        std.mem.writeInt(u32, head[magic.len + 8 ..][0..4], sum, .little);
        if (!f.writeAll(&.{ &head, data }) or !f.move(.new, .kept)) f.drop(.new);
    }

    fn writeAll(f: *File, parts: []const []const u8) bool {
        var buf: [1024]u8 = undefined;
        const fd = std.c.open(f.path(&buf, .new) orelse return false, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .CLOEXEC = true }, @as(std.c.mode_t, 0o600));
        if (fd < 0) return false;
        defer _ = std.c.close(fd);
        for (parts) |part| {
            var n: usize = 0;
            while (n < part.len) {
                const put = std.c.write(fd, part[n..].ptr, part.len - n);
                if (put <= 0) return false;
                n += @intCast(put);
            }
        }
        return true;
    }
};

/// Many threads make pipelines with the cache at once; the saver reads it alone, because the size of its
/// data must not change between the two calls that take it.
pub const Share = struct {
    m: gpu.Lock = .{},
    cv: gpu.Cond = .{},
    users: u32 = 0,
    alone: bool = false,

    pub fn enter(s: *Share) void {
        s.m.lock();
        while (s.alone) s.cv.wait(&s.m);
        s.users += 1;
        s.m.unlock();
    }

    pub fn leave(s: *Share) void {
        s.m.lock();
        s.users -= 1;
        if (s.users == 0) s.cv.broadcast();
        s.m.unlock();
    }

    pub fn enterAlone(s: *Share) void {
        s.m.lock();
        while (s.alone or s.users > 0) s.cv.wait(&s.m);
        s.alone = true;
        s.m.unlock();
    }

    pub fn leaveAlone(s: *Share) void {
        s.m.lock();
        s.alone = false;
        s.cv.broadcast();
        s.m.unlock();
    }
};
