//! The C ABI of the GPU service (GPU14, GPU15): `libboink_gpu` (export.zig over gpu.zig) defines
//! one table, `boink_gpu_api`. The Android engine reaches it through a weak reference to
//! `libboink_gpu.a`, the macOS engine loads `libboink_gpu.dylib`. An app that never calls core
//! `GpuDevice` gets neither (platforms/android/apk.sh, scripts/macos.sh bundle), so the engine
//! finds no table and answers status 3; the app has no byte of gpu.zig.
//!
//! What a host does with the table (DVUI, macOS, Android, iOS):
//! - The kinds 120 to 138 go to `submit` as they came: `kind`, `num`, `text` and `body` are those
//!   of the wire, `scope` is the task. 127 (free) has its own entry, `free`.
//! - 145 (an image or a texture file, decoded and uploaded into a layer): the host decodes, then
//!   gives `text` as it came and the texels as `body` to `submit_owned`, so they are not copied.
//! - `follow!` needs nothing of the host: after `surface` with a new size, each texture that follows
//!   it is made again before the next request, with its bind groups. Its handle stays.
//! - A `Target` surface that has a native window is presented by kind 130 alone, not by a list.
//! - A frame list has one answer in `take_frame` for each `ReadBuffer` and each `TimeSections`.
//! - The host answers kind 158 (`Facts`) itself, and drops the posts to ports of its own services
//!   (from 0x80000000) that it does not have.
// 2 added `screen` (DVUI); 3 added `frame_list` and `take_frame`; 4 added `submit_owned`; 5 added
// `lists_waiting`; 6 added `list_work`.
pub const version: u32 = 6;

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

/// Gives the bytes of a `submit_owned` back to the host. Called once, on any thread.
pub const Release = *const fn (ctx: ?*anyopaque, token: u64) callconv(.c) void;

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
    /// Version 2 (DVUI): the picture of the surface `name` with no native surface, as BGRA rows,
    /// for tests and `--headless` tools only (no window host calls it);
    /// the ticket of its answer (`num` is `W << 32 | H`), 0 when out of memory.
    screen: *const fn (s: *anyopaque, name: [*]const u8, name_len: usize) callconv(.c) u64,
    /// Version 3: queue the command list of one turn of a frame loop (copied). `frame`: the number
    /// of its readbacks; `arrival` 1: an arrival turn. 1, or 0 when out of memory.
    frame_list: *const fn (s: *anyopaque, list: [*]const u8, list_len: usize, frame: u64, arrival: u32) callconv(.c) u32,
    /// 1 and the arrivals since the last take (`body`: `Frame.Raw.readbacks`, `text`: the reports
    /// of `Frame.Raw.events`; either may be empty), else 0. `wake` with ticket 0 says there are some.
    take_frame: *const fn (s: *anyopaque, out: *Answer) callconv(.c) u32,
    /// Version 4: `submit` with no copy of `body`. The service reads `body` until it calls
    /// `release(ctx, token)`. 0: nothing was queued, and `release` is not called.
    submit_owned: *const fn (s: *anyopaque, kind: u32, num: u64, text: [*]const u8, text_len: usize, body: [*]const u8, body_len: usize, scope: u64, release: Release, ctx: ?*anyopaque, token: u64) callconv(.c) u64,
    /// Version 5: the lists of `frame_list` that the GPU thread has not begun. A frame loop on a display link
    /// skips a refresh while some wait. Else the pictures of a slow GPU come later and later.
    lists_waiting: *const fn (s: *anyopaque) callconv(.c) u32,
    /// Version 6 (Linux and Android): the id of the GPU thread, 0 before its first `frame_list`, and in `work_ns` how
    /// long it worked for the last one, without the wait for the window.
    list_work: *const fn (s: *anyopaque, work_ns: *u64) callconv(.c) i32,
};
