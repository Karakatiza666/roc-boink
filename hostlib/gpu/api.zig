//! The C ABI of the GPU service (GPU14, GPU15): `libboink_gpu` (export.zig over gpu.zig) defines
//! one table, `boink_gpu_api`. The Android engine reaches it through a weak reference to
//! `libboink_gpu.a`, the macOS engine loads `libboink_gpu.dylib`. An app that never calls core
//! `GpuDevice` gets neither (platforms/android/apk.sh, scripts/macos.sh bundle), so the engine
//! finds no table and answers status 3; the app has no byte of gpu.zig.
pub const version: u32 = 2;

/// An answer (gpu.zig `Answer`); `text` and `body` belong to the service until `drop`.
pub const Answer = extern struct {
    status: u16 = 0,
    num: u64 = 0,
    text: ?[*]u8 = null,
    text_len: usize = 0,
    body: ?[*]u8 = null,
    body_len: usize = 0,
};

pub const Wake = *const fn (ctx: ?*anyopaque, ticket: u64) callconv(.c) void;

pub const Api = extern struct {
    version: u32,
    /// Start the GPU thread; null when it could not start. `host` names the host in texts.
    start: *const fn (wake: Wake, ctx: ?*anyopaque, host: [*]const u8, host_len: usize) callconv(.c) ?*anyopaque,
    stop: *const fn (s: *anyopaque) callconv(.c) void,
    /// A waiting kind (the request is copied); its ticket, 0 when out of memory.
    submit: *const fn (s: *anyopaque, kind: u32, num: u64, text: [*]const u8, text_len: usize, body: [*]const u8, body_len: usize, scope: u64) callconv(.c) u64,
    /// 1 and the answer of `ticket` when it is ready, else 0.
    take: *const fn (s: *anyopaque, ticket: u64, out: *Answer) callconv(.c) u32,
    drop: *const fn (s: *anyopaque, a: *Answer) callconv(.c) void,
    cancel: *const fn (s: *anyopaque, ticket: u64) callconv(.c) void,
    free: *const fn (s: *anyopaque, handle: u64) callconv(.c) void,
    end_scope: *const fn (s: *anyopaque, scope: u64) callconv(.c) void,
    /// `what` 0 laid out (`native` null: no window), 1 a new size, 2 it goes (returns when the GPU
    /// thread has let go of `native`).
    surface: *const fn (s: *anyopaque, name: [*]const u8, name_len: usize, native: ?*anyopaque, w: u32, h: u32, what: u32) callconv(.c) void,
    /// Version 2 (DVUI): the picture of the surface `name` with no native surface, as BGRA rows;
    /// the ticket of its answer (`num` is `W << 32 | H`), 0 when out of memory.
    screen: *const fn (s: *anyopaque, name: [*]const u8, name_len: usize) callconv(.c) u64,
};
