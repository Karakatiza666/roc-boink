//! The connections of `pf.WebSocket` (kinds 20 to 28 of `Host.call!`). The host owns the wire: it opens,
//! frames, answers Pings and closes. This file keeps the messages that no task took yet, and says
//! what each kind answers. `tasks.zig` parks the tasks and calls the host.
//!
//! Main thread only. What comes from the host was sent by the other end, so each number and text is
//! checked here.
const std = @import("std");

/// What the engine asks of the host (`boink_host_parts.socket`, BOINK_SOCKET_* of boink_engine.h).
pub const Ask = enum(u32) { open = 1, text = 2, binary = 3, close = 4, drop = 5 };

/// What the host tells (`boink_engine_socket`).
pub const Event = enum(u32) { opened = 1, failed = 2, text = 3, binary = 4, closed = 5, sent = 6 };

pub const HostFn = *const fn (id: u32, what: u32, num: u64, bytes: ?[*]const u8, len: usize) callconv(.c) void;

/// The bytes that may wait for a task. A connection with more is closed: its task does not take them.
pub const max_waiting: usize = 64 << 20;
/// The messages that may wait. Without it, empty messages could fill the memory.
pub const max_messages = 65_536;
/// The longest reason of a close (RFC 6455, 5.5).
const max_reason = 123;

pub const End = struct { code: u16, reason: []u8, clean: bool, by: By };
pub const By = enum(u8) { peer = 0, us = 1, transport = 2 };
pub const Message = struct { is_text: bool, bytes: []u8 };

pub fn Sockets(comptime Owner: type, comptime Waiter: type) type {
    return struct {
        const Self = @This();

        pub const Socket = struct {
            id: u32,
            owner: Owner,
            max: u64,
            state: enum { opening, open, closing, ended } = .opening,
            /// The protocol of an open connection, or why it did not open.
            said: []u8 = &.{},
            messages: std.ArrayList(Message) = .empty,
            /// The first message that no task took, and the bytes from there on.
            first: usize = 0,
            waiting: usize = 0,
            /// Bytes that the host did not send yet.
            unsent: u64 = 0,
            end: ?End = null,
            waiter: ?Waiter = null,
        };

        gpa: std.mem.Allocator,
        all: std.ArrayList(*Socket) = .empty,
        next: u32 = 1,

        pub fn deinit(s: *Self) void {
            while (s.all.pop()) |x| s.free(x);
            s.all.deinit(s.gpa);
        }

        fn free(s: *Self, x: *Socket) void {
            for (x.messages.items[x.first..]) |m| s.gpa.free(m.bytes);
            x.messages.deinit(s.gpa);
            s.gpa.free(x.said);
            if (x.end) |e| s.gpa.free(e.reason);
            s.gpa.destroy(x);
        }

        pub fn open(s: *Self, owner: Owner, max: u64) !*Socket {
            const x = try s.gpa.create(Socket);
            errdefer s.gpa.destroy(x);
            x.* = .{ .id = s.next, .owner = owner, .max = max };
            try s.all.append(s.gpa, x);
            s.next +%= 1;
            if (s.next == 0) s.next = 1;
            return x;
        }

        pub fn find(s: *Self, id: u64) ?*Socket {
            for (s.all.items) |x| if (x.id == id) return x;
            return null;
        }

        pub fn remove(s: *Self, x: *Socket) void {
            for (s.all.items, 0..) |y, i| if (y == x) {
                _ = s.all.swapRemove(i);
                return s.free(x);
            };
        }

        /// The next connection of `owner`, whose scope ended.
        pub fn ofOwner(s: *Self, owner: Owner) ?*Socket {
            for (s.all.items) |x| if (x.owner == owner) return x;
            return null;
        }

        /// The next message for a task, which frees its bytes.
        pub fn take(s: *Self, x: *Socket) ?Message {
            _ = s;
            if (x.first == x.messages.items.len) return null;
            const m = x.messages.items[x.first];
            x.first += 1;
            x.waiting -= m.bytes.len;
            // A task that is always one message behind must not keep the room of all that it took.
            const left = x.messages.items.len - x.first;
            if (left <= x.first) {
                std.mem.copyForwards(Message, x.messages.items[0..left], x.messages.items[x.first..]);
                x.messages.shrinkRetainingCapacity(left);
                x.first = 0;
            }
            return m;
        }

        fn ended(s: *Self, x: *Socket, code: u16, reason: []const u8, clean: bool, by: By) !void {
            const n = @min(reason.len, max_reason);
            const text = if (std.unicode.utf8ValidateSlice(reason[0..n])) reason[0..n] else "";
            x.end = .{ .code = code, .reason = try s.gpa.dupe(u8, text), .clean = clean, .by = by };
            x.state = .ended;
        }

        /// What the host tells of connection `id`. Gives what the host has to do about it.
        pub fn hear(s: *Self, id: u32, what: Event, num: u64, bytes: []const u8) !struct { socket: ?*Socket, close: u16 = 0 } {
            const x = s.find(id) orelse return .{ .socket = null };
            if (x.state == .ended) return .{ .socket = null };
            switch (what) {
                .opened, .failed => {
                    if (x.state != .opening) return .{ .socket = null };
                    x.said = try s.gpa.dupe(u8, if (std.unicode.utf8ValidateSlice(bytes)) bytes else "");
                    x.state = if (what == .opened) .open else .ended;
                },
                .text, .binary => {
                    if (x.state == .opening) return .{ .socket = null };
                    if (bytes.len > x.max or x.waiting + bytes.len > max_waiting or x.messages.items.len - x.first == max_messages) {
                        try s.ended(x, 1009, "message too big", false, .us);
                        return .{ .socket = x, .close = 1009 };
                    }
                    if (what == .text and !std.unicode.utf8ValidateSlice(bytes)) {
                        try s.ended(x, 1007, "not UTF-8", false, .us);
                        return .{ .socket = x, .close = 1007 };
                    }
                    const own = try s.gpa.dupe(u8, bytes);
                    errdefer s.gpa.free(own);
                    try x.messages.append(s.gpa, .{ .is_text = what == .text, .bytes = own });
                    x.waiting += bytes.len;
                },
                .closed => {
                    if (x.state == .opening) {
                        x.state = .ended;
                        return .{ .socket = x };
                    }
                    const clean = num >> 16 & 1 == 1;
                    try s.ended(x, @truncate(num), bytes, clean, if (x.state == .closing) .us else if (clean) .peer else .transport);
                },
                .sent => x.unsent -|= num,
            }
            return .{ .socket = x };
        }
    };
}

/// The codes that an app may give to `close!`.
pub fn mayClose(code: u64, reason: []const u8) bool {
    const known = switch (code) {
        1000...1003, 1007...1011, 3000...4999 => true,
        else => false,
    };
    return known and reason.len <= max_reason;
}

// ------------------------------------------------------------------ tests

const testing = std.testing;
const T = Sockets(u32, u32);

fn opened(s: *T, max: u64) !*T.Socket {
    const x = try s.open(7, max);
    _ = try s.hear(x.id, .opened, 0, "");
    return x;
}

test "messages wait in their order, and the end comes after them" {
    var s = T{ .gpa = testing.allocator };
    defer s.deinit();
    const x = try s.open(7, 100);
    try testing.expect((try s.hear(x.id, .text, 0, "early")).socket == null);
    try testing.expect((try s.hear(x.id, .opened, 0, "chat")).socket == x);
    try testing.expect((try s.hear(x.id, .opened, 0, "again")).socket == null);
    try testing.expect(x.state == .open and std.mem.eql(u8, x.said, "chat"));
    _ = try s.hear(x.id, .text, 0, "one");
    _ = try s.hear(x.id, .binary, 0, &.{ 0, 255 });
    _ = try s.hear(x.id, .closed, 1 << 16 | 4001, "bye");
    try testing.expectEqual(@as(usize, 5), x.waiting);
    const one = s.take(x).?;
    defer testing.allocator.free(one.bytes);
    const two = s.take(x).?;
    defer testing.allocator.free(two.bytes);
    try testing.expect(one.is_text and std.mem.eql(u8, one.bytes, "one") and !two.is_text and two.bytes[1] == 255);
    try testing.expect(s.take(x) == null and x.waiting == 0);
    const e = x.end.?;
    try testing.expect(e.code == 4001 and e.clean and e.by == .peer and std.mem.eql(u8, e.reason, "bye"));
    try testing.expect((try s.hear(x.id, .text, 0, "late")).socket == null);
}

test "a message that is too long, too many of them, and a text that is no UTF-8 end the connection" {
    var s = T{ .gpa = testing.allocator };
    defer s.deinit();
    const x = try opened(&s, 4);
    try testing.expectEqual(@as(u16, 0), (try s.hear(x.id, .binary, 0, "1234")).close);
    try testing.expectEqual(@as(u16, 1009), (try s.hear(x.id, .binary, 0, "12345")).close);
    try testing.expect(x.end.?.by == .us and x.messages.items.len == 1);
    const y = try opened(&s, 4);
    try testing.expectEqual(@as(u16, 1007), (try s.hear(y.id, .text, 0, "\xff")).close);
    const z = try opened(&s, 100);
    z.waiting = max_waiting - 2;
    try testing.expectEqual(@as(u16, 1009), (try s.hear(z.id, .binary, 0, "123")).close);
    z.waiting = 0;
    const w = try opened(&s, 4);
    for (0..max_messages) |_| try testing.expectEqual(@as(u16, 0), (try s.hear(w.id, .text, 0, "")).close);
    try testing.expectEqual(@as(u16, 1009), (try s.hear(w.id, .text, 0, "")).close);
}

test "a task that is always behind keeps no room for the messages that it took" {
    var s = T{ .gpa = testing.allocator };
    defer s.deinit();
    const x = try opened(&s, 4);
    for (0..3) |i| _ = try s.hear(x.id, .binary, 0, &.{@intCast(i)});
    for (3..1000) |i| {
        _ = try s.hear(x.id, .binary, 0, &.{@truncate(i)});
        const m = s.take(x).?;
        defer testing.allocator.free(m.bytes);
        try testing.expectEqual(@as(u8, @truncate(i - 3)), m.bytes[0]);
        try testing.expect(x.messages.items.len <= 8);
    }
}

test "who ended it" {
    var s = T{ .gpa = testing.allocator };
    defer s.deinit();
    const lost = try opened(&s, 4);
    _ = try s.hear(lost.id, .closed, 1006, "");
    try testing.expect(lost.end.?.by == .transport and !lost.end.?.clean);
    const own = try opened(&s, 4);
    own.state = .closing;
    _ = try s.hear(own.id, .closed, 1 << 16 | 1000, "\xff");
    try testing.expect(own.end.?.by == .us and own.end.?.clean and own.end.?.reason.len == 0);
    const never = try s.open(7, 4);
    _ = try s.hear(never.id, .failed, 0, "no route");
    try testing.expect(never.state == .ended and never.end == null and std.mem.eql(u8, never.said, "no route"));
}

test "a task that ends gives up its own connections, and no others" {
    var s = T{ .gpa = testing.allocator };
    defer s.deinit();
    _ = try s.open(1, 4);
    const b = try s.open(2, 4);
    _ = try s.open(1, 4);
    while (s.ofOwner(1)) |x| s.remove(x);
    try testing.expect(s.all.items.len == 1 and s.find(b.id) == b and s.find(99) == null);
    b.unsent = 5;
    _ = try s.hear(b.id, .sent, 9, "");
    try testing.expectEqual(@as(u64, 0), b.unsent);
}

test "the codes of a close" {
    for ([_]u64{ 1000, 1001, 3000, 4999 }) |c| try testing.expect(mayClose(c, "x"));
    for ([_]u64{ 0, 999, 1004, 1005, 1006, 1015, 2999, 5000, 65536 + 1000 }) |c| try testing.expect(!mayClose(c, ""));
    const long: [124]u8 = @splat('a');
    try testing.expect(mayClose(1000, long[0..123]) and !mayClose(1000, &long));
}
