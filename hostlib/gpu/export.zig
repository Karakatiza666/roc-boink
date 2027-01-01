//! The root of `libboink_gpu` (GPU14, GPU15): gpu.zig behind the C table of api.zig, for an engine
//! that takes it only into apps that call core `GpuDevice`: a `.a` that Android links, a `.dylib`
//! that the macOS engine loads. wgpu-native is the app's `libwgpu_native`, loaded at the first GPU
//! kind (`boink_wgpu_dynamic`). An app of iOS links the `.a` of both.
const std = @import("std");
const builtin = @import("builtin");
const gpu = @import("gpu");
const api = @import("api");

pub const boink_wgpu_dynamic = builtin.os.tag != .ios;

/// Zig keeps the signal stack of a thread (256 KiB of zeros) in the file, and bionic has its own. Stack traces and the
/// network of `std.Io` have no use in an app.
pub const std_options: std.Options = if (builtin.abi.isAndroid()) .{ .signal_stack_size = null, .allow_stack_tracing = false, .networking = false } else .{};

/// Zig 0.17 has no debug output for iOS: `std.Io.Threaded` does not compile there.
pub const std_options_debug_io: std.Io = if (builtin.os.tag == .ios) .failing else std.Io.Threaded.global_single_threaded.io();

extern fn malloc(n: usize) ?*anyopaque;
extern fn free(p: ?*anyopaque) void;
extern fn realloc(p: ?*anyopaque, n: usize) ?*anyopaque;

// The C heap (thread-safe), as the engine's: 16-byte alignment at most.
const heap: std.mem.Allocator = .{ .ptr = undefined, .vtable = &.{
    .alloc = struct {
        fn f(_: *anyopaque, n: usize, a: std.mem.Alignment, _: usize) ?[*]u8 {
            if (a.toByteUnits() > 16) return null;
            return @ptrCast(malloc(n));
        }
    }.f,
    .resize = std.mem.Allocator.noResize,
    .remap = struct {
        fn f(_: *anyopaque, m: []u8, a: std.mem.Alignment, n: usize, _: usize) ?[*]u8 {
            if (a.toByteUnits() > 16) return null;
            return @ptrCast(realloc(m.ptr, n));
        }
    }.f,
    .free = struct {
        fn f(_: *anyopaque, m: []u8, _: std.mem.Alignment, _: usize) void {
            free(m.ptr);
        }
    }.f,
} };

const Host = struct { svc: *gpu.Service, wake: api.Wake, ctx: ?*anyopaque };

/// The service options of the next `start` (the DVUI GPU host sets them; the defaults are those of
/// Android and macOS).
pub var options: struct { backends: gpu.Backends = .os, software: bool = true, fail_device: bool = false, no_screen: bool = false, cache_folder: ?[]const u8 = null, app_version: u64 = 0 } = .{};

/// The service of a handle of `start` (the DVUI GPU host, which links this file).
pub fn serviceOf(s: *anyopaque) *gpu.Service {
    return hostOf(s).svc;
}

const DlInfo = extern struct { fname: ?[*:0]const u8, fbase: ?*anyopaque, sname: ?[*:0]const u8, saddr: ?*anyopaque };
extern fn dladdr(addr: *const anyopaque, info: *DlInfo) c_int;

/// Android 13 and later set `TMPDIR` to the cache folder of the app. An older one keeps no pipelines, and
/// this way an app with no GPU has no code for it. Each installation of a version of the app is in a
/// folder of another name, so the path of this library is the version.
fn androidCache() void {
    options.cache_folder = std.mem.span(std.c.getenv("TMPDIR") orelse return);
    var info: DlInfo = undefined;
    if (dladdr(&boink_gpu_api, &info) != 0) if (info.fname) |f| {
        options.app_version = std.hash.Wyhash.hash(0, std.mem.span(f));
        return;
    };
    options.cache_folder = null;
}

fn wakeOf(ctx: ?*anyopaque, ticket: u64) void {
    const h: *Host = @ptrCast(@alignCast(ctx.?));
    h.wake(h.ctx, ticket);
}

fn hostOf(s: *anyopaque) *Host {
    return @ptrCast(@alignCast(s));
}

fn start(wake: api.Wake, ctx: ?*anyopaque, host: [*]const u8, host_len: usize) callconv(.c) ?*anyopaque {
    const h = heap.create(Host) catch return null;
    const name = heap.dupe(u8, host[0..host_len]) catch {
        heap.destroy(h);
        return null;
    };
    h.* = .{ .svc = undefined, .wake = wake, .ctx = ctx };
    if (comptime builtin.abi.isAndroid()) androidCache();
    h.svc = gpu.Service.start(heap, .{ .wake = &wakeOf, .ctx = h, .host = name, .backends = options.backends, .software = options.software, .fail_device = options.fail_device, .no_screen = options.no_screen, .cache_folder = options.cache_folder, .app_version = options.app_version }) catch {
        heap.free(name);
        heap.destroy(h);
        return null;
    };
    return h;
}

fn stop(s: *anyopaque) callconv(.c) void {
    const h = hostOf(s);
    const name = h.svc.opts.host;
    h.svc.stop();
    heap.free(name);
    heap.destroy(h);
}

fn submit(s: *anyopaque, kind: u32, num: u64, text: [*]const u8, text_len: usize, body: [*]const u8, body_len: usize, scope: u64) callconv(.c) u64 {
    return hostOf(s).svc.submit(kind, num, text[0..text_len], body[0..body_len], scope) catch 0;
}

/// A `submit_owned` in the queue.
const Owned = struct {
    release: api.Release,
    ctx: ?*anyopaque,
    token: u64,

    fn done(ctx: ?*anyopaque, _: u64) void {
        const o: *Owned = @ptrCast(@alignCast(ctx.?));
        const x = o.*;
        heap.destroy(o);
        x.release(x.ctx, x.token);
    }
};

fn submitOwned(s: *anyopaque, kind: u32, num: u64, text: [*]const u8, text_len: usize, body: [*]const u8, body_len: usize, scope: u64, release: api.Release, ctx: ?*anyopaque, token: u64) callconv(.c) u64 {
    const o = heap.create(Owned) catch return 0;
    o.* = .{ .release = release, .ctx = ctx, .token = token };
    return hostOf(s).svc.submitHeld(kind, num, text[0..text_len], body[0..body_len], scope, .{ .ctx = o, .release = &Owned.done, .token = 0 }) catch {
        heap.destroy(o);
        return 0;
    };
}

fn take(s: *anyopaque, ticket: u64, out: *api.Answer) callconv(.c) u32 {
    const a = hostOf(s).svc.take(ticket) orelse return 0;
    out.* = .{ .status = a.status, .num = a.num, .text = a.text.ptr, .text_len = a.text.len, .body = a.body.ptr, .body_len = a.body.len };
    return 1;
}

fn frameList(s: *anyopaque, list: [*]const u8, list_len: usize, frame: u64, arrival: u32) callconv(.c) u32 {
    hostOf(s).svc.frameList(list[0..list_len], frame, arrival != 0) catch return 0;
    return 1;
}

fn listsWaiting(s: *anyopaque) callconv(.c) u32 {
    return hostOf(s).svc.listsWaiting();
}

fn listWork(s: *anyopaque, work_ns: *u64) callconv(.c) i32 {
    const work = &hostOf(s).svc.list_work;
    work_ns.* = work.ns.load(.monotonic);
    return work.thread.load(.monotonic);
}

fn takeFrame(s: *anyopaque, out: *api.Answer) callconv(.c) u32 {
    const a = hostOf(s).svc.takeFrame() orelse return 0;
    out.* = .{ .status = a.status, .text = a.text.ptr, .text_len = a.text.len, .body = a.body.ptr, .body_len = a.body.len };
    return 1;
}

fn drop(_: *anyopaque, a: *api.Answer) callconv(.c) void {
    var x: gpu.Answer = .{ .status = a.status, .text = if (a.text) |p| p[0..a.text_len] else &.{}, .body = if (a.body) |p| p[0..a.body_len] else &.{} };
    x.deinit(heap);
    a.* = .{};
}

fn cancel(s: *anyopaque, ticket: u64) callconv(.c) void {
    hostOf(s).svc.cancel(ticket);
}

fn freeHandle(s: *anyopaque, handle: u64) callconv(.c) void {
    hostOf(s).svc.free(handle);
}

fn endScope(s: *anyopaque, scope: u64) callconv(.c) void {
    hostOf(s).svc.endScope(scope);
}

fn surface(s: *anyopaque, name: [*]const u8, name_len: usize, native: ?*anyopaque, w: u32, h: u32, what: u32) callconv(.c) void {
    const svc = hostOf(s).svc;
    const n = name[0..name_len];
    switch (what) {
        0 => {
            svc.surfaceReady(n, if (native) |p| (if (builtin.os.tag.isDarwin()) gpu.Native{ .metal_layer = p } else gpu.Native{ .android_window = p }) else .none, w, h);
            // The host releases a window that the system took.
            if (native == null) svc.sync();
        },
        1 => svc.surfaceResized(n, w, h),
        else => {
            svc.surfaceGone(n);
            svc.sync();
        },
    }
}

fn screen(s: *anyopaque, name: [*]const u8, name_len: usize) callconv(.c) u64 {
    return hostOf(s).svc.screenSubmit(name[0..name_len]) catch 0;
}

pub export const boink_gpu_api: api.Api = .{
    .version = api.version,
    .start = &start,
    .stop = &stop,
    .submit = &submit,
    .take = &take,
    .drop = &drop,
    .cancel = &cancel,
    .free = &freeHandle,
    .end_scope = &endScope,
    .surface = &surface,
    .screen = &screen,
    .frame_list = &frameList,
    .take_frame = &takeFrame,
    .submit_owned = &submitOwned,
    .lists_waiting = &listsWaiting,
    .list_work = &listWork,
};
