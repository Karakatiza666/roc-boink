//! The spec platform's host (docs/BOINK_SPECS.md 16): a cell of boxed Roc
//! values per slot, standard output, the command line and file reads, and the
//! Roc runtime hooks. No engine: the runner is core's TestHost.
//! Usage: <app built on platforms/spec> SPEC.scm...
const std = @import("std");

extern fn malloc(n: usize) ?*anyopaque;
extern fn free(p: ?*anyopaque) void;
extern fn realloc(p: ?*anyopaque, n: usize) ?*anyopaque;
extern fn write(fd: c_int, buf: [*]const u8, n: usize) isize;
extern fn exit(code: c_int) noreturn;
extern fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
extern fn read(fd: c_int, buf: [*]u8, n: usize) isize;
extern fn close(fd: c_int) c_int;

const RocStr = extern struct {
    bytes: ?[*]u8,
    capacity_or_alloc_ptr: usize,
    length: usize,

    fn slice(self: *const RocStr) []const u8 {
        if (@as(isize, @bitCast(self.length)) < 0) {
            const p: [*]const u8 = @ptrCast(self);
            return p[0 .. p[@sizeOf(RocStr) - 1] ^ 0x80];
        }
        return if (self.bytes) |b| b[0..self.length] else &.{};
    }

    /// A new string with refcount 1 (the layout of roc_platform_abi.zig's `fromSlice`).
    fn from(s: []const u8) RocStr {
        if (s.len < @sizeOf(RocStr)) {
            var r = RocStr{ .bytes = null, .capacity_or_alloc_ptr = 0, .length = 0 };
            const p: [*]u8 = @ptrCast(&r);
            @memcpy(p[0..s.len], s);
            p[@sizeOf(RocStr) - 1] = @as(u8, @intCast(s.len)) | 0x80;
            return r;
        }
        const base: [*]u8 = @ptrCast(malloc(@sizeOf(usize) + s.len) orelse die("out of memory"));
        const data = base + @sizeOf(usize);
        const rc: *isize = @ptrCast(@alignCast(base));
        rc.* = 1;
        @memcpy(data[0..s.len], s);
        return .{ .bytes = data, .capacity_or_alloc_ptr = s.len << 1, .length = s.len };
    }
};

fn out(fd: c_int, b: []const u8) void {
    var rest = b;
    while (rest.len > 0) {
        const n = write(fd, rest.ptr, rest.len);
        if (n <= 0) return;
        rest = rest[@intCast(n)..];
    }
}

fn die(msg: []const u8) noreturn {
    out(2, "spec host: ");
    out(2, msg);
    out(2, "\n");
    exit(2);
}

export fn roc_alloc(len: usize, alignment: usize) callconv(.c) ?*anyopaque {
    _ = alignment;
    return malloc(len);
}
export fn roc_dealloc(p: ?*anyopaque, alignment: usize) callconv(.c) void {
    _ = alignment;
    free(p);
}
export fn roc_realloc(p: ?*anyopaque, n: usize, alignment: usize) callconv(.c) ?*anyopaque {
    _ = alignment;
    return realloc(p, n);
}
export fn roc_dbg(b: [*]const u8, l: usize) callconv(.c) void {
    out(2, b[0..l]);
    out(2, "\n");
}
export fn roc_expect_failed(b: [*]const u8, l: usize) callconv(.c) void {
    out(2, "expect failed: ");
    out(2, b[0..l]);
    out(2, "\n");
}
export fn roc_crashed(b: [*]const u8, l: usize) callconv(.c) void {
    out(2, "crashed: ");
    out(2, b[0..l]);
    out(2, "\n");
    exit(1);
}

// The cell: one boxed value per slot (platforms/spec/main.roc names the slots).
// A box moves in with `cell_put` and out with `cell_take`, so its refcount is unchanged.
var cells: [2]?*anyopaque = .{ null, null };

export fn roc_cell_put(slot: u32, b: ?*anyopaque) callconv(.c) void {
    if (slot >= cells.len) die("no such cell slot");
    if (cells[slot] != null) die("cell slot is full");
    cells[slot] = b;
}
export fn roc_cell_take(slot: u32) callconv(.c) ?*anyopaque {
    if (slot >= cells.len) die("no such cell slot");
    const b = cells[slot] orelse die("cell slot is empty");
    cells[slot] = null;
    return b;
}

// The strings Roc passes are not released: the program is short-lived.
export fn roc_print(s: RocStr) callconv(.c) void {
    out(1, s.slice());
}

var args: std.ArrayList([]const u8) = .empty;

export fn roc_arg(i: u32) callconv(.c) RocStr {
    if (i >= args.items.len) die("no such argument");
    return RocStr.from(args.items[i]);
}

export fn roc_read(path: RocStr) callconv(.c) RocStr {
    const p = path.slice();
    var name: std.ArrayList(u8) = .empty;
    defer name.deinit(std.heap.c_allocator);
    name.appendSlice(std.heap.c_allocator, p) catch die("out of memory");
    name.append(std.heap.c_allocator, 0) catch die("out of memory");
    const fd = open(@ptrCast(name.items.ptr), 0);
    if (fd < 0) {
        out(2, "spec host: cannot read ");
        out(2, p);
        out(2, "\n");
        exit(2);
    }
    defer _ = close(fd);
    var data: std.ArrayList(u8) = .empty;
    defer data.deinit(std.heap.c_allocator);
    var buf: [65536]u8 = undefined;
    while (true) {
        const n = read(fd, &buf, buf.len);
        if (n < 0) die("read failed");
        if (n == 0) break;
        data.appendSlice(std.heap.c_allocator, buf[0..@intCast(n)]) catch die("out of memory");
    }
    return RocStr.from(data.items);
}

extern fn roc_spec_main(count: u32) callconv(.c) i32;

pub fn main(init: std.process.Init.Minimal) u8 {
    var it = init.args.iterate();
    _ = it.next();
    while (it.next()) |a| args.append(std.heap.c_allocator, a) catch die("out of memory");
    if (args.items.len == 0) die("usage: APP SPEC.scm...");
    return @intCast(roc_spec_main(@intCast(args.items.len)));
}
