//! Where the records of a command list of a turn go (contract 1 of core `Encoder`), by the rule of
//! platforms/web/www/game.js (`route`): each `Post` to its service, and the list to the GPU when it
//! has a record for the GPU. Only the framing and the op of a GPU record are read here. The GPU
//! service checks the rest and reports what is wrong.
const std = @import("std");

/// The first port of the services of the host (core `Audio.port`, `Controls.port`). Below it are the
/// services of the app.
pub const host_port: u32 = 0x80000000;
/// The posts that the one walk of a list holds. A list with more of them is walked a second time.
pub const max_held = 32;

const contract = 1;
const post_op = 0x0601;
const mark_op = 0x0401;
const begin_pass_op = 0x0101;

const Post = struct { port: u32, stamp: u64, bytes: []const u8 };

/// Give the posts of `list` to `sink` in their order, and tell whether the list goes to the GPU: it
/// has a record for it, or the list is broken, which the GPU service reports. A broken list gives no
/// post, and neither does a list of an arrival turn with a render pass.
///
/// `sink.post(port, stamp, bytes)` takes a post to a service of the app. `sink.hostPost(port, bytes)`
/// takes one to a service of the host, which gives no mail. A sink without `hostPost` has no such
/// service, and the post is dropped. The bytes are of the list.
pub fn route(list: []const u8, arrival: bool, sink: anytype) bool {
    var held: [max_held]Post = undefined;
    var count: usize = 0;
    var gpu = false;
    var it = Records.init(list) catch return true;
    while (it.next() catch return true) |r| switch (r.op) {
        post_op => {
            const p = postOf(r) orelse return true;
            if (count < max_held) held[count] = p;
            count += 1;
        },
        mark_op => {},
        begin_pass_op => {
            if (arrival) return true;
            gpu = true;
        },
        0x0102...0x010C, 0x0201...0x0209, 0x0402 => gpu = true,
        else => return true,
    };
    if (count <= max_held) {
        for (held[0..count]) |p| give(sink, p);
        return gpu;
    }
    it = Records.init(list) catch unreachable;
    while (it.next() catch unreachable) |r| if (r.op == post_op) give(sink, postOf(r).?);
    return gpu;
}

fn give(sink: anytype, p: Post) void {
    if (p.port < host_port) return sink.post(p.port, p.stamp, p.bytes);
    if (@hasDecl(@TypeOf(sink.*), "hostPost")) sink.hostPost(p.port, p.bytes);
}

const Record = struct { op: u16, args: []const u8 };

const Records = struct {
    list: []const u8,
    at: usize = 4,

    fn init(list: []const u8) error{Broken}!Records {
        if (list.len < 4 or word(list, 0) != contract) return error.Broken;
        return .{ .list = list };
    }

    fn next(it: *Records) error{Broken}!?Record {
        const rest = it.list[it.at..];
        if (rest.len == 0) return null;
        if (rest.len < 4) return error.Broken;
        const head = word(rest, 0);
        var words: u64 = head >> 16;
        var args_at: usize = 1;
        if (words == 0) {
            // The long form: the length is the second word.
            if (rest.len < 8) return error.Broken;
            words = word(rest, 1);
            args_at = 2;
        }
        if (words < args_at or 4 * words > rest.len) return error.Broken;
        const len: usize = @intCast(4 * words);
        it.at += len;
        return .{ .op = @truncate(head), .args = rest[4 * args_at .. len] };
    }
};

/// The words of a `Post`: port, stamp (2), byte count, then the bytes with padding. Null when the
/// length is wrong.
fn postOf(r: Record) ?Post {
    if (r.args.len < 16) return null;
    const count = word(r.args, 3);
    if (r.args.len != 16 + std.mem.alignForward(u64, count, 4)) return null;
    return .{ .port = word(r.args, 0), .stamp = word(r.args, 1) | @as(u64, word(r.args, 2)) << 32, .bytes = r.args[16..][0..count] };
}

fn word(b: []const u8, i: usize) u32 {
    return std.mem.readInt(u32, b[4 * i ..][0..4], .little);
}

const testing = std.testing;

const Ports = struct {
    seen: std.ArrayList(u32) = .empty,
    pub fn post(t: *Ports, port: u32, _: u64, _: []const u8) void {
        t.seen.append(testing.allocator, port) catch unreachable;
    }
};

test "posts in their order at the limit of the one walk, and none to a host that has no service" {
    for ([_]u32{ 0, 1, max_held - 1, max_held, max_held + 1, 3 * max_held }) |n| {
        var list: std.ArrayList(u8) = .empty;
        defer list.deinit(testing.allocator);
        try list.appendSlice(testing.allocator, std.mem.asBytes(&[_]u32{contract}));
        for (0..n + 1) |i| {
            const port: u32 = if (i == n / 2) host_port else @intCast(i);
            try list.appendSlice(testing.allocator, std.mem.asBytes(&[_]u32{ post_op | 5 << 16, port, 0, 0, 0 }));
        }
        var sink: Ports = .{};
        defer sink.seen.deinit(testing.allocator);
        try testing.expect(!route(list.items, false, &sink));
        try testing.expectEqual(n, sink.seen.items.len);
        try testing.expect(std.sort.isSorted(u32, sink.seen.items, {}, std.sort.asc(u32)));
    }
}

test "a list cut at any byte gives no post or the posts of its whole records" {
    const words = [_]u32{ contract, post_op | 6 << 16, 7, 0, 0, 3, 0x00CCBBAA, post_op, 6, 8, 0, 0, 0 };
    const list = std.mem.asBytes(&words);
    for (0..list.len + 1) |len| {
        var sink: Ports = .{};
        defer sink.seen.deinit(testing.allocator);
        const broken = route(list[0..len], false, &sink);
        const whole: usize = switch (len) {
            4 => 0,
            28 => 1,
            list.len => 2,
            else => {
                try testing.expect(broken);
                try testing.expectEqual(0, sink.seen.items.len);
                continue;
            },
        };
        try testing.expect(!broken);
        try testing.expectEqual(whole, sink.seen.items.len);
    }
}
