//! The GPU command list of `core` `Encoder` (contract 1): little-endian words, the record framing
//! with the long form, the arguments of each op and the range rules that need no GPU object
//! (CMDS 3.3, R5, R8, R9). `gpu.zig` checks the handles and runs the records. Also the record
//! layouts of `Frame.Raw.readbacks` and of the reports in `Frame.Raw.events`.
const std = @import("std");

pub const max_reads = 256;
pub const max_read_bytes: u64 = 4 << 20;
/// The offset alignment of a binding window (the WebGPU default, on every host).
pub const window_align = 256;
/// The record index of an error that only the GPU library found.
pub const no_index: u32 = 0xFFFFFFFF;

pub fn word(b: []const u8, i: usize) u32 {
    return std.mem.readInt(u32, b[i * 4 ..][0..4], .little);
}

fn wide(b: []const u8, i: usize) u64 {
    return word(b, i) | @as(u64, word(b, i + 1)) << 32;
}

/// One record: `args` are the words after the header (and after the length of the long form).
pub const Record = struct { index: u32, op: u16, args: []const u8 };

pub const Iterator = struct {
    list: []const u8,
    at: usize = 4,
    /// The records read so far: the index of a bad record when `next` fails.
    index: u32 = 0,

    pub fn init(list: []const u8) error{BadContract}!Iterator {
        if (list.len < 4 or word(list, 0) != 1) return error.BadContract;
        return .{ .list = list };
    }

    pub fn next(it: *Iterator) error{BadLength}!?Record {
        const left = it.list.len - it.at;
        if (left == 0) return null;
        if (left < 4) return error.BadLength;
        const head = word(it.list[it.at..], 0);
        var len: u64 = head >> 16;
        var args: u64 = 1;
        if (len == 0) {
            if (left < 8) return error.BadLength;
            len = word(it.list[it.at..], 1);
            args = 2;
        }
        if (len < args or len * 4 > left) return error.BadLength;
        const r: Record = .{ .index = it.index, .op = @truncate(head), .args = it.list[it.at + @as(usize, @intCast(args)) * 4 .. it.at + @as(usize, @intCast(len)) * 4] };
        it.at += @intCast(len * 4);
        it.index += 1;
        return r;
    }
};

pub const Cmd = union(enum) {
    write: struct { buffer: u32, offset: u64, data: []const u8 },
    dispatch: Dispatch,
    copy: struct { source: u32, source_offset: u64, target: u32, target_offset: u64, len: u64 },
    clear: struct { buffer: u32, offset: u64, len: u64 },
    read: Read,
    /// `Mark` (the host's, not the GPU's).
    nothing,
    /// The host's too: it sends the bytes to the service of `port`.
    post: struct { port: u32, stamp: u64, data: []const u8 },
    /// `TimeSections`: the GPU time of each section of the list, as one readback.
    time_sections: struct { tag: u32, stamp: u64 },
    /// The render records 0x0101 to 0x010C, the order of core `Encoder`.
    begin_pass: BeginPass,
    end_pass,
    pipeline: u32,
    /// `offsets`: one word for each dynamic offset.
    group: struct { index: u32, group: u32, offsets: []const u8 },
    vertex: struct { slot: u32, buffer: u32, offset: u64 },
    index: struct { buffer: u32, bits: u32, offset: u64 },
    /// vertices, instances, first_vertex, first_instance.
    draw: [4]u32,
    draw_indexed: struct { indices: u32, instances: u32, first: u32, base: i32, first_instance: u32 },
    /// x, y, width, height, min depth, max depth.
    viewport: [6]f32,
    scissor: [4]u32,
    /// 0x010B `DrawIndirect` and 0x010C `DrawIndexedIndirect`: the arguments are at `offset` of `buffer`.
    draw_indirect: Indirect,
    draw_indexed_indirect: Indirect,
    /// 0x0202 `WriteTexture`: `data` has `bytes_per_row` bytes for each row of texels, or of blocks
    /// in a compressed format.
    write_texture: struct { texture: u32, x: u32, y: u32, w: u32, h: u32, bytes_per_row: u32, level: u32, layer: u32, data: []const u8 },
    /// A render op that no native host runs yet.
    later,
};

fn float(a: []const u8, i: usize) f32 {
    return @bitCast(word(a, i));
}

/// A render record: it is inside a pass, or begins one.
pub fn isRender(op: u16) bool {
    return op >= 0x0101 and op <= 0x010C;
}

/// 0x0101. The handles `color`, `resolve` and `depth` are 0 for none.
pub const BeginPass = struct {
    color: u32,
    resolve: u32,
    flags: u32,
    clear: [4]f32,
    depth: u32,
    depth_clear: f32,

    pub const keep_color = 1;
    pub const keep_depth = 2;
    pub const drop_color = 4;
    pub const drop_depth = 8;

    pub fn has(b: BeginPass, flag: u32) bool {
        return b.flags & flag != 0;
    }

    /// Why no device can run the pass, whatever its handles are, else null.
    pub fn rule(b: BeginPass) ?[]const u8 {
        if (b.flags > 15) return "unknown flags of a pass";
        if (b.color == 0 and b.depth == 0) return "a pass with no color and no depth";
        if (b.color == 0 and b.resolve != 0) return "a resolve target with no color";
        return null;
    }
};

/// Arguments in a buffer: of a dispatch 12 bytes, of a draw 16, of an indexed draw 20.
pub const Indirect = struct { buffer: u32, offset: u64 };

pub const Read = struct { buffer: u32, offset: u64, len: u32, tag: u32, stamp: u64 };

/// `invocations`: x, y and z count invocations (x is rounded up to workgroups), else workgroups.
/// `entries`: `n` entries of one word (a handle), or of five (`windows`).
pub const Dispatch = struct {
    pipeline: u32,
    x: u32,
    y: u32,
    z: u32,
    n: u32,
    invocations: bool,
    windows: bool,
    entries: []const u8,
    /// 0x0209: the workgroups are three words of this buffer; `x`, `y`, `z` are not used.
    indirect: ?Indirect = null,

    pub const Entry = struct { id: u32, offset: u64 = 0, size: u64 = 0 };

    pub fn entry(d: Dispatch, i: usize) Entry {
        if (!d.windows) return .{ .id = word(d.entries, i) };
        const at = i * 5;
        return .{ .id = word(d.entries, at), .offset = wide(d.entries, at + 1), .size = wide(d.entries, at + 3) };
    }
};

/// The arguments of a record; `BadLength` when its length is not that of its op, `UnknownOp`.
pub fn decode(r: Record) error{ BadLength, UnknownOp }!Cmd {
    const a = r.args;
    const n: u64 = a.len / 4;
    switch (r.op) {
        0x0201 => {
            if (n < 4) return error.BadLength;
            const count = word(a, 3);
            if (n != 4 + words_of(count)) return error.BadLength;
            return .{ .write = .{ .buffer = word(a, 0), .offset = wide(a, 1), .data = a[16..][0..count] } };
        },
        0x0203 => {
            if (n < 3) return error.BadLength;
            const k = word(a, 2);
            if (n != 3 + @as(u64, k)) return error.BadLength;
            return .{ .dispatch = .{ .pipeline = word(a, 0), .x = word(a, 1), .y = 1, .z = 1, .n = k, .invocations = true, .windows = false, .entries = a[12..] } };
        },
        0x0204, 0x0205 => {
            if (n < 5) return error.BadLength;
            const k = word(a, 4);
            const windows = r.op == 0x0205;
            if (n != 5 + @as(u64, k) * @as(u64, if (windows) 5 else 1)) return error.BadLength;
            return .{ .dispatch = .{ .pipeline = word(a, 0), .x = word(a, 1), .y = word(a, 2), .z = word(a, 3), .n = k, .invocations = !windows, .windows = windows, .entries = a[20..] } };
        },
        0x0209 => {
            if (n < 5) return error.BadLength;
            const k = word(a, 4);
            if (n != 5 + @as(u64, k) * 5) return error.BadLength;
            return .{ .dispatch = .{ .pipeline = word(a, 0), .x = 0, .y = 0, .z = 0, .n = k, .invocations = false, .windows = true, .entries = a[20..], .indirect = .{ .buffer = word(a, 1), .offset = wide(a, 2) } } };
        },
        0x010B, 0x010C => {
            if (n != 3) return error.BadLength;
            const x: Indirect = .{ .buffer = word(a, 0), .offset = wide(a, 1) };
            return if (r.op == 0x010B) .{ .draw_indirect = x } else .{ .draw_indexed_indirect = x };
        },
        0x0206 => {
            if (n != 8) return error.BadLength;
            return .{ .copy = .{ .source = word(a, 0), .source_offset = wide(a, 1), .target = word(a, 3), .target_offset = wide(a, 4), .len = wide(a, 6) } };
        },
        0x0207 => {
            if (n != 5) return error.BadLength;
            return .{ .clear = .{ .buffer = word(a, 0), .offset = wide(a, 1), .len = wide(a, 3) } };
        },
        0x0208 => {
            if (n != 7) return error.BadLength;
            return .{ .read = .{ .buffer = word(a, 0), .offset = wide(a, 1), .len = word(a, 3), .tag = word(a, 4), .stamp = wide(a, 5) } };
        },
        0x0401 => {
            if (n < 1 or n != 1 + words_of(word(a, 0))) return error.BadLength;
            return .nothing;
        },
        0x0402 => {
            if (n != 3) return error.BadLength;
            return .{ .time_sections = .{ .tag = word(a, 0), .stamp = wide(a, 1) } };
        },
        0x0601 => {
            if (n < 4 or n != 4 + words_of(word(a, 3))) return error.BadLength;
            return .{ .post = .{ .port = word(a, 0), .stamp = wide(a, 1), .data = a[16..][0..word(a, 3)] } };
        },
        0x0101 => {
            if (n != 9) return error.BadLength;
            return .{ .begin_pass = .{ .color = word(a, 0), .resolve = word(a, 1), .flags = word(a, 2), .clear = .{ float(a, 3), float(a, 4), float(a, 5), float(a, 6) }, .depth = word(a, 7), .depth_clear = float(a, 8) } };
        },
        0x0102 => {
            if (n != 0) return error.BadLength;
            return .end_pass;
        },
        0x0103 => {
            if (n != 1) return error.BadLength;
            return .{ .pipeline = word(a, 0) };
        },
        0x0104 => {
            if (n < 3 or n != 3 + @as(u64, word(a, 2))) return error.BadLength;
            return .{ .group = .{ .index = word(a, 0), .group = word(a, 1), .offsets = a[12..] } };
        },
        0x0105 => {
            if (n != 4) return error.BadLength;
            return .{ .vertex = .{ .slot = word(a, 0), .buffer = word(a, 1), .offset = wide(a, 2) } };
        },
        0x0106 => {
            if (n != 4) return error.BadLength;
            return .{ .index = .{ .buffer = word(a, 0), .bits = word(a, 1), .offset = wide(a, 2) } };
        },
        0x0107 => {
            if (n != 4) return error.BadLength;
            return .{ .draw = .{ word(a, 0), word(a, 1), word(a, 2), word(a, 3) } };
        },
        0x0108 => {
            if (n != 5) return error.BadLength;
            return .{ .draw_indexed = .{ .indices = word(a, 0), .instances = word(a, 1), .first = word(a, 2), .base = @bitCast(word(a, 3)), .first_instance = word(a, 4) } };
        },
        0x0109 => {
            if (n != 6) return error.BadLength;
            return .{ .viewport = .{ float(a, 0), float(a, 1), float(a, 2), float(a, 3), float(a, 4), float(a, 5) } };
        },
        0x010A => {
            if (n != 4) return error.BadLength;
            return .{ .scissor = .{ word(a, 0), word(a, 1), word(a, 2), word(a, 3) } };
        },
        0x0202 => {
            if (n < 9) return error.BadLength;
            const count = word(a, 6);
            if (n != 9 + words_of(count)) return error.BadLength;
            return .{ .write_texture = .{ .texture = word(a, 0), .x = word(a, 1), .y = word(a, 2), .w = word(a, 3), .h = word(a, 4), .bytes_per_row = word(a, 5), .level = word(a, 7), .layer = word(a, 8), .data = a[36..][0..count] } };
        },
        // Every later render op too, as the web and Blitz answer it.
        0x010D...0x01FF => return .later,
        else => return error.UnknownOp,
    }
}

fn words_of(count: u32) u64 {
    return (@as(u64, count) + 3) / 4;
}

/// `off` + `len` is at most `size`.
pub fn within(off: u64, len: u64, size: u64) bool {
    return off <= size and len <= size - off;
}

pub fn pad4(n: u64) u64 {
    return (n +| 3) & ~@as(u64, 3);
}

/// R5: the size of the window `offset`, `size` (0: to the end) of a buffer of `len` bytes, or why not.
pub fn window(len: u64, offset: u64, size: u64, stride: u32, max: u64) union(enum) { size: u64, bad: []const u8 } {
    if (offset % window_align != 0) return .{ .bad = "a window offset is a multiple of 256" };
    if (offset > len) return .{ .bad = "a window past the end of the buffer" };
    const s = if (size == 0) pad4(len) - offset else size;
    if (s == 0 or s % 4 != 0) return .{ .bad = "a window size is a multiple of 4 and not 0" };
    if (size != 0 and !within(offset, size, len)) return .{ .bad = "a window past the end of the buffer" };
    if (s > max) return .{ .bad = "a window over the largest storage binding" };
    if (stride > 0 and s % stride != 0) return .{ .bad = "a window size is a multiple of the stride" };
    return .{ .size = s };
}

/// R8: why the copy cannot run, else null.
pub fn copyRule(source_len: u64, source_offset: u64, target_len: u64, target_offset: u64, len: u64, same: bool) ?[]const u8 {
    if (source_offset % 4 != 0 or target_offset % 4 != 0 or len % 4 != 0) return "copy offsets and size are multiples of 4";
    if (!within(source_offset, len, source_len) or !within(target_offset, len, target_len)) return "a copy past the end of a buffer";
    if (same and len > 0 and source_offset < target_offset + len and target_offset < source_offset + len) return "a copy onto its own source";
    return null;
}

/// R9: the bytes that a clear writes (`len` 0: to the end), or why not.
pub fn clearRule(buffer_len: u64, offset: u64, len: u64) union(enum) { size: u64, bad: []const u8 } {
    if (offset % 4 != 0 or len % 4 != 0) return .{ .bad = "clear offset and size are multiples of 4" };
    if (!within(offset, len, buffer_len)) return .{ .bad = "a clear past the end of the buffer" };
    return .{ .size = if (len == 0) pad4(buffer_len) - offset else len };
}

fn put(list: *std.ArrayList(u8), gpa: std.mem.Allocator, v: u32) !void {
    var b: [4]u8 = undefined;
    std.mem.writeInt(u32, &b, v, .little);
    try list.appendSlice(gpa, &b);
}

fn putPadded(list: *std.ArrayList(u8), gpa: std.mem.Allocator, data: []const u8) !void {
    try list.appendSlice(gpa, data);
    try list.appendNTimes(gpa, 0, @intCast(pad4(data.len) - data.len));
}

/// One answer of `Frame.Raw.readbacks` onto `list` (the contract word first when it is empty).
pub fn putReadback(list: *std.ArrayList(u8), gpa: std.mem.Allocator, tag: u32, stamp: u64, frame: u64, status: u32, data: []const u8) !void {
    try list.ensureUnusedCapacity(gpa, 36 + @as(usize, @intCast(pad4(data.len))));
    if (list.items.len == 0) try put(list, gpa, 1);
    const head = [_]u32{ @intCast(8 + pad4(data.len) / 4), tag, @truncate(stamp), @truncate(stamp >> 32), @truncate(frame), @truncate(frame >> 32), status, @intCast(data.len) };
    for (head) |w| try put(list, gpa, w);
    try putPadded(list, gpa, data);
}

/// The ops of the reports (`Frame.Report`).
pub const command_invalid: u16 = 0x8001;
/// A pass with a depth texture or a resolve target of another size than its target: skipped.
pub const pass_invalid: u16 = 0x8002;
pub const device_lost: u16 = 0x8004;
pub const unsupported: u16 = 0x8005;
pub const service_lost: u16 = 0x8006;
pub const service_behind: u16 = 0x8007;

/// One report record of `Frame.Raw.events` onto `list`; `index` for `command_invalid` (the
/// record) and `service_lost` (the port) alone.
pub fn putReport(list: *std.ArrayList(u8), gpa: std.mem.Allocator, op: u16, index: u32, text: []const u8) !void {
    const t = text[0..@min(text.len, 1024)];
    const with_index = op == command_invalid or op == service_lost;
    const len: u32 = @intCast((if (with_index) @as(u64, 3) else 2) + pad4(t.len) / 4);
    try list.ensureUnusedCapacity(gpa, 4 + len * 4);
    if (list.items.len == 0) try put(list, gpa, 1);
    try put(list, gpa, op | len << 16);
    if (with_index) try put(list, gpa, index);
    try put(list, gpa, @intCast(t.len));
    try putPadded(list, gpa, t);
}

/// `ServiceBehind`: the port and the messages that wait.
pub fn putBehind(list: *std.ArrayList(u8), gpa: std.mem.Allocator, port: u32, depth: u32) !void {
    if (list.items.len == 0) try put(list, gpa, 1);
    for ([_]u32{ @as(u32, service_behind) | 3 << 16, port, depth }) |w| try put(list, gpa, w);
}

// ------------------------------------------------------------------ tests

fn words(comptime w: []const u32) [w.len * 4]u8 {
    var b: [w.len * 4]u8 = undefined;
    for (w, 0..) |v, i| std.mem.writeInt(u32, b[i * 4 ..][0..4], v, .little);
    return b;
}

test "framing: the contract, the short and the long form, bad lengths" {
    const t = std.testing;
    try t.expectError(error.BadContract, Iterator.init(""));
    try t.expectError(error.BadContract, Iterator.init(&words(&.{2})));
    var it = try Iterator.init(&words(&.{ 1, 0x0002_0401, 0, 0x0401, 3, 0 }));
    const a = (try it.next()).?;
    try t.expectEqual(@as(usize, 4), a.args.len);
    try t.expectEqual(@as(u32, 0), a.index);
    const b = (try it.next()).?;
    try t.expectEqual(@as(u16, 0x0401), b.op);
    try t.expectEqual(@as(usize, 4), b.args.len);
    try t.expectEqual(@as(u32, 1), b.index);
    try t.expectEqual(@as(?Record, null), try it.next());
    // Past the end; a long form with no length word, with length 0 and 1.
    const bad = [_][]const u8{ &words(&.{ 1, 0x0003_0401, 0 }), &words(&.{ 1, 0x0401 }), &words(&.{ 1, 0x0401, 0 }), &words(&.{ 1, 0x0401, 1 }), &(words(&.{1}) ++ [2]u8{ 0, 0 }) };
    for (bad) |list| {
        var i = try Iterator.init(list);
        try t.expectError(error.BadLength, i.next());
    }
}

test "arguments: each op, a wrong length and an unknown op" {
    const t = std.testing;
    const rec = struct {
        fn f(op: u16, args: []const u8) Record {
            return .{ .index = 0, .op = op, .args = args };
        }
    }.f;
    const w = (try decode(rec(0x0201, &words(&.{ 7, 2, 1, 5, 0x04030201, 5 })))).write;
    try t.expectEqual(@as(u64, 0x1_0000_0002), w.offset);
    try t.expectEqualSlices(u8, &.{ 1, 2, 3, 4, 5 }, w.data);
    const d = (try decode(rec(0x0205, &words(&.{ 3, 4, 5, 6, 1, 7, 256, 0, 512, 0 })))).dispatch;
    try t.expect(d.windows and !d.invocations and d.x == 4 and d.y == 5 and d.z == 6);
    try t.expectEqual(Dispatch.Entry{ .id = 7, .offset = 256, .size = 512 }, d.entry(0));
    const g = (try decode(rec(0x0204, &words(&.{ 3, 4, 5, 6, 1, 7 })))).dispatch;
    try t.expect(g.invocations and g.z == 6 and g.entry(0).id == 7);
    const c = (try decode(rec(0x0206, &words(&.{ 7, 4, 0, 9, 8, 0, 32, 0 })))).copy;
    try t.expect(c.source == 7 and c.source_offset == 4 and c.target == 9 and c.target_offset == 8 and c.len == 32);
    const r = (try decode(rec(0x0208, &words(&.{ 7, 4, 0, 12, 5, 2, 1 })))).read;
    try t.expect(r.len == 12 and r.tag == 5 and r.stamp == 0x1_0000_0002);
    try t.expectError(error.BadLength, decode(rec(0x0201, &words(&.{ 7, 0, 0, 9, 1 }))));
    try t.expectError(error.BadLength, decode(rec(0x0203, &words(&.{ 3, 100, 2, 7 }))));
    try t.expectError(error.BadLength, decode(rec(0x0205, &words(&.{ 3, 1, 1, 1, 1, 7 }))));
    try t.expectError(error.BadLength, decode(rec(0x0207, &words(&.{ 7, 0, 0, 0 }))));
    try t.expectError(error.UnknownOp, decode(rec(0x0777, "")));
    const p = (try decode(rec(0x0101, &words(&.{ 7, 8, 9, 0x3F800000, 0, 0, 0x3F800000, 9, 0x3F000000 })))).begin_pass;
    try t.expect(p.color == 7 and p.resolve == 8 and p.has(BeginPass.keep_color) and p.has(BeginPass.drop_depth) and !p.has(BeginPass.keep_depth) and !p.has(BeginPass.drop_color));
    try t.expect(p.clear[0] == 1 and p.clear[3] == 1 and p.depth == 9 and p.depth_clear == 0.5);
    const gr = (try decode(rec(0x0104, &words(&.{ 1, 5, 2, 256, 512 })))).group;
    try t.expect(gr.index == 1 and gr.group == 5 and gr.offsets.len == 8 and word(gr.offsets, 1) == 512);
    const vb = (try decode(rec(0x0105, &words(&.{ 1, 7, 4, 1 })))).vertex;
    try t.expect(vb.slot == 1 and vb.buffer == 7 and vb.offset == 0x1_0000_0004);
    const ib = (try decode(rec(0x0106, &words(&.{ 7, 32, 8, 0 })))).index;
    try t.expect(ib.buffer == 7 and ib.bits == 32 and ib.offset == 8);
    const di = (try decode(rec(0x0108, &words(&.{ 6, 2, 1, 0xFFFFFFFF, 3 })))).draw_indexed;
    try t.expect(di.indices == 6 and di.instances == 2 and di.base == -1 and di.first_instance == 3);
    const wt = (try decode(rec(0x0202, &words(&.{ 7, 1, 2, 2, 1, 8, 5, 3, 4, 0x04030201, 5 })))).write_texture;
    try t.expect(wt.level == 3 and wt.layer == 4);
    try t.expect(wt.texture == 7 and wt.x == 1 and wt.y == 2 and wt.w == 2 and wt.h == 1 and wt.bytes_per_row == 8);
    try t.expectEqualSlices(u8, &.{ 1, 2, 3, 4, 5 }, wt.data);
    try t.expectError(error.BadLength, decode(rec(0x0101, &words(&.{ 7, 0, 0, 0, 0, 0, 0, 0 }))));
    try t.expectError(error.BadLength, decode(rec(0x0104, &words(&.{ 1, 5, 1 }))));
    try t.expectError(error.BadLength, decode(rec(0x0202, &words(&.{ 7, 1, 2, 2, 1, 8, 5, 0, 0, 1 }))));
    const ts = (try decode(rec(0x0402, &words(&.{ 5, 2, 1 })))).time_sections;
    try t.expect(ts.tag == 5 and ts.stamp == 0x1_0000_0002);
    try t.expectError(error.BadLength, decode(rec(0x0402, &words(&.{ 5, 2 }))));
    try t.expectEqual(Cmd.end_pass, try decode(rec(0x0102, "")));
    const ni = (try decode(rec(0x010B, &words(&.{ 7, 16, 1 })))).draw_indirect;
    try t.expect(ni.buffer == 7 and ni.offset == 0x1_0000_0010);
    const nx = (try decode(rec(0x010C, &words(&.{ 9, 20, 0 })))).draw_indexed_indirect;
    try t.expect(nx.buffer == 9 and nx.offset == 20);
    const dx = (try decode(rec(0x0209, &words(&.{ 3, 7, 16, 0, 1, 9, 256, 0, 4, 0 })))).dispatch;
    try t.expect(dx.pipeline == 3 and dx.windows and !dx.invocations and dx.indirect.?.buffer == 7 and dx.indirect.?.offset == 16);
    try t.expectEqual(Dispatch.Entry{ .id = 9, .offset = 256, .size = 4 }, dx.entry(0));
    try t.expectError(error.BadLength, decode(rec(0x0209, &words(&.{ 3, 7, 16, 0, 1, 9 }))));
    try t.expectError(error.BadLength, decode(rec(0x0209, &words(&.{ 3, 7, 16, 0 }))));
    try t.expectError(error.BadLength, decode(rec(0x010B, &words(&.{ 7, 16 }))));
    try t.expectError(error.BadLength, decode(rec(0x010C, &words(&.{ 7, 16, 0, 0 }))));
    try t.expectEqual(Cmd.later, try decode(rec(0x010D, "")));
    try t.expect(isRender(0x0101) and isRender(0x010C) and !isRender(0x010D) and !isRender(0x0201));
}

test "the rules of a pass that need no handle" {
    const t = std.testing;
    const ok: BeginPass = .{ .color = 7, .resolve = 8, .flags = 15, .clear = @splat(0), .depth = 9, .depth_clear = 1 };
    try t.expect(ok.rule() == null);
    var p = ok;
    p.color = 0;
    try t.expect(p.rule() != null);
    p.resolve = 0;
    try t.expect(p.rule() == null);
    p.depth = 0;
    try t.expect(p.rule() != null);
    p = ok;
    p.flags = 16;
    try t.expect(p.rule() != null);
}

test "windows, copies and clears (R5, R8, R9)" {
    const t = std.testing;
    try t.expectEqual(@as(u64, 768), window(1024, 256, 0, 4, 4096).size);
    try t.expectEqual(@as(u64, 8), window(1024, 256, 8, 4, 4096).size);
    try t.expect(window(1024, 128, 4, 0, 4096) == .bad);
    try t.expect(window(1024, 0, 6, 0, 4096) == .bad);
    try t.expect(window(1024, 0, 8, 12, 4096) == .bad);
    try t.expect(window(1024, 768, 512, 0, 4096) == .bad);
    try t.expect(window(1024, 1024, 0, 0, 4096) == .bad);
    try t.expect(window(1024, 0, 0, 0, 512) == .bad);
    try t.expectEqual(@as(?[]const u8, null), copyRule(64, 0, 64, 32, 32, true));
    try t.expect(copyRule(64, 0, 64, 16, 32, true) != null);
    try t.expect(copyRule(64, 16, 64, 0, 32, true) != null);
    try t.expectEqual(@as(?[]const u8, null), copyRule(64, 0, 64, 16, 32, false));
    try t.expect(copyRule(64, 2, 64, 0, 4, false) != null);
    try t.expect(copyRule(64, 60, 64, 0, 8, false) != null);
    try t.expectEqual(@as(u64, 56), clearRule(64, 8, 0).size);
    try t.expectEqual(@as(u64, 16), clearRule(64, 8, 16).size);
    try t.expect(clearRule(64, 8, 64) == .bad);
    try t.expect(clearRule(64, 2, 0) == .bad);
}

test "the readback and report records" {
    const t = std.testing;
    const gpa = t.allocator;
    var l: std.ArrayList(u8) = .empty;
    defer l.deinit(gpa);
    try putReadback(&l, gpa, 5, 0x1_0000_0002, 3, 200, &.{ 1, 2, 3, 4, 5 });
    try putReadback(&l, gpa, 6, 8, 9, 12, "");
    try t.expectEqualSlices(u8, &words(&.{ 1, 10, 5, 2, 1, 3, 0, 200, 5, 0x04030201, 5, 8, 6, 8, 0, 9, 0, 12, 0 }), l.items);
    l.clearRetainingCapacity();
    try putReport(&l, gpa, command_invalid, 3, "read!");
    try putReport(&l, gpa, device_lost, 0, "a");
    try t.expectEqualSlices(u8, &words(&.{ 1, 0x0005_8001, 3, 5, 0x64616572, 0x21, 0x0003_8004, 1, 0x61 }), l.items);
}
