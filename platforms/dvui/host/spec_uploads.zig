//! The pace of uploads in the spec host, as in a web spec and platforms/blitz/host/src/media.rs: the
//! frames are the `advance` steps, and one frame takes 4 MiB of the parts of `libboink_media`.
//! The library does not pace in a spec host (`unpaced`), so its GPU service is wrapped here: a part
//! waits for room, and the library knows it by a ticket of its own.

const std = @import("std");
const media_api = @import("media_api");
const completion = @import("hostio").completion;

const gpa = std.heap.c_allocator;
const frame_bytes: i64 = 4 << 20;
/// Tickets of the parts, apart from those of the GPU service.
const first_ticket: u64 = 1 << 62;

const Release = *const fn (ctx: ?*anyopaque, token: u64) callconv(.c) void;

const Part = struct {
    ticket: u64,
    kind: u32,
    num: u64,
    text: []u8,
    body: [*]const u8,
    body_len: usize,
    scope: u64,
    release: Release,
    ctx: ?*anyopaque,
    token: u64,
};

var real: media_api.Gpu = undefined;
var lock: completion.Lock = .{};
var waiting: std.ArrayList(Part) = .empty;
/// The parts that went to the GPU: its ticket, then ours.
var sent: std.AutoHashMapUnmanaged(u64, u64) = .empty;
var last: u64 = first_ticket;
var room: i64 = frame_bytes;
var queued: *const fn () void = undefined;

/// The GPU service for the library. `wake` says that a part waits for `pump`.
pub fn wrap(gpu: media_api.Gpu, wake: *const fn () void) media_api.Gpu {
    real = gpu;
    queued = wake;
    var out = gpu;
    out.submit_owned = &submit;
    out.take = &take;
    return out;
}

fn submit(_: *anyopaque, kind: u32, num: u64, text: [*]const u8, text_len: usize, body: [*]const u8, body_len: usize, scope: u64, release: Release, ctx: ?*anyopaque, token: u64) callconv(.c) u64 {
    const copy = gpa.dupe(u8, text[0..text_len]) catch return 0;
    lock.lock();
    last += 1;
    const ticket = last;
    waiting.append(gpa, .{ .ticket = ticket, .kind = kind, .num = num, .text = copy, .body = body, .body_len = body_len, .scope = scope, .release = release, .ctx = ctx, .token = token }) catch {
        lock.unlock();
        gpa.free(copy);
        return 0;
    };
    lock.unlock();
    queued();
    return ticket;
}

fn take(_: *anyopaque, ticket: u64, out: *media_api.Answer) callconv(.c) u32 {
    lock.lock();
    defer lock.unlock();
    var it = sent.iterator();
    while (it.next()) |e| if (e.value_ptr.* == ticket) {
        const taken = real.take(real.ctx, e.key_ptr.*, out);
        if (taken != 0) _ = sent.remove(e.key_ptr.*);
        return taken;
    };
    return 0;
}

/// The GPU thread: our ticket of the part with the GPU's `ticket`, else `ticket`.
pub fn mine(ticket: u64) u64 {
    lock.lock();
    defer lock.unlock();
    return sent.get(ticket) orelse ticket;
}

/// The main thread: send the parts that this frame has room for.
pub fn pump() void {
    lock.lock();
    defer lock.unlock();
    while (waiting.items.len > 0 and room > 0) {
        const p = waiting.orderedRemove(0);
        defer gpa.free(p.text);
        room -= @intCast(p.body_len);
        const ticket = real.submit_owned(real.ctx, p.kind, p.num, p.text.ptr, p.text.len, p.body, p.body_len, p.scope, p.release, p.ctx, p.token);
        if (ticket != 0) sent.put(gpa, ticket, p.ticket) catch {};
    }
}

/// A part waits for the next frame, and no part is on its way.
pub fn stalled() bool {
    lock.lock();
    defer lock.unlock();
    return waiting.items.len > 0 and room <= 0 and sent.count() == 0;
}

/// `host upload-room N`: the bytes that the parts of this frame may still take.
pub fn setRoom(n: i64) void {
    lock.lock();
    defer lock.unlock();
    room = n;
}

/// An `advance` step.
pub fn frame() void {
    lock.lock();
    room = @min(room + frame_bytes, frame_bytes);
    lock.unlock();
    pump();
}
