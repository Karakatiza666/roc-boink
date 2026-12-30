//! The C ABI of files, pictures, sounds and saves for native hosts: `libboink_media` (export.zig over
//! media.zig) defines one table, `boink_media_api`. Of sounds it has only the calls, and finds the rest
//! in `libboink_audio` (audio_api.zig). A host takes the library only into an app that
//! uses core `Asset`, `Audio` or `Saves`, in the way of `boink_gpu_api` (hostlib/gpu/api.zig). Without
//! it the host answers 3 to the kinds below and has none of the facts `assets`, `audio` and `saves`.
//!
//! What a host does with the table:
//! - The kinds 143 to 146, 153, 154 and 159 go to `submit` as they came. `wake` says that a ticket has
//!   its answer. It runs on any thread, and can come before `submit` has returned.
//! - 147, 155 and 156 go to `tell`, and a post of a frame loop to the port 0x80000001 too, as kind 156
//!   with the port as `num`. They have no answer.
//! - When a task ends, `cancel` its tickets and `end_scope` its scope.
//! - Give `gpu` the GPU service after it started, and null before it stops. In the wake of the GPU
//!   service ask `gpu_answer` first: 1 means that the ticket was one of an upload.
//! - Call `frame` once for each frame that is shown, with the length of its command list. Uploads
//!   share 4 MiB with the list.
//! - The words 192 to 196 of the fixed block of a frame loop are those of `audio_state`.
//! - Call `hide` when the app is hidden and shown, and `flush` before the system can kill the app.
pub const version: u32 = 1;

/// `text` and `body` belong to the service until `drop`. The layout is that of hostlib/gpu/api.zig.
pub const Answer = extern struct {
    status: u16 = 0,
    num: u64 = 0,
    text: ?[*]u8 = null,
    text_len: usize = 0,
    body: ?[*]u8 = null,
    body_len: usize = 0,
};

pub const Wake = *const fn (ctx: ?*anyopaque, ticket: u64) callconv(.c) void;

/// The functions of `boink_gpu_api` with these names, and its handle as `ctx`. Another GPU service
/// gives its own: kind 145 with the texts of hostlib/gpu/table.zig `Into`. `submit_owned` must not
/// call `wake` before it returns.
pub const Gpu = extern struct {
    ctx: *anyopaque,
    submit_owned: *const fn (s: *anyopaque, kind: u32, num: u64, text: [*]const u8, text_len: usize, body: [*]const u8, body_len: usize, scope: u64, release: *const fn (ctx: ?*anyopaque, token: u64) callconv(.c) void, ctx: ?*anyopaque, token: u64) callconv(.c) u64,
    take: *const fn (s: *anyopaque, ticket: u64, out: *Answer) callconv(.c) u32,
    drop: *const fn (s: *anyopaque, a: *Answer) callconv(.c) void,
};

/// The files of the app where they are not in a folder, as in the APK of an Android app
/// (files.zig `Opener`). Called on several threads at once.
pub const Opener = extern struct {
    ctx: ?*anyopaque,
    /// The file at a path in `assets/`, and its length. Null: there is none.
    open: *const fn (ctx: ?*anyopaque, path: [*]const u8, path_len: usize, len: *u64) callconv(.c) ?*anyopaque,
    /// Read exactly `n` bytes from byte `at`. 0 for an error.
    read: *const fn (ctx: ?*anyopaque, file: *anyopaque, at: u64, out: [*]u8, n: usize) callconv(.c) u32,
    close: *const fn (ctx: ?*anyopaque, file: *anyopaque) callconv(.c) void,
};

/// Zero is right for every field that the host does not use. `start` copies the texts. Paths are
/// UTF-8 with `/`.
pub const Options = extern struct {
    wake: Wake,
    ctx: ?*anyopaque = null,
    /// The folder `assets/` of the app, or `opener`. With neither, `open!` answers 7.
    assets: ?[*]const u8 = null,
    assets_len: usize = 0,
    opener: ?*const Opener = null,
    /// The folder of the saves of this app, in the data folder of the user and not in a cache. It is
    /// made at the first write. Null: 159 answers 3.
    saves: ?[*]const u8 = null,
    saves_len: usize = 0,
    /// For spec hosts. 1: do not look for a sound device. The mixer runs in real time and nobody hears it.
    silent: u32 = 0,
    /// For spec hosts. 1: uploads do not wait for frames.
    unpaced: u32 = 0,
};

pub const Api = extern struct {
    version: u32,
    /// Null: no memory. No thread starts before the first job.
    start: *const fn (o: *const Options) callconv(.c) ?*anyopaque,
    /// Finishes the saves that were asked for. No other call may run or follow.
    stop: *const fn (s: *anyopaque) callconv(.c) void,
    /// A kind that waits. The request is copied. Its ticket, 0 when out of memory.
    submit: *const fn (s: *anyopaque, kind: u32, num: u64, text: [*]const u8, text_len: usize, body: [*]const u8, body_len: usize, scope: u64) callconv(.c) u64,
    /// 1 and the answer of `ticket` when it is ready, else 0.
    take: *const fn (s: *anyopaque, ticket: u64, out: *Answer) callconv(.c) u32,
    drop: *const fn (s: *anyopaque, a: *Answer) callconv(.c) void,
    /// The ticket gets the answer 2 at once. A write of a save still happens.
    cancel: *const fn (s: *anyopaque, ticket: u64) callconv(.c) void,
    end_scope: *const fn (s: *anyopaque, scope: u64) callconv(.c) void,
    /// A kind with no answer. It does not wait.
    tell: *const fn (s: *anyopaque, kind: u32, num: u64, body: [*]const u8, body_len: usize) callconv(.c) void,
    /// The GPU service (copied), or null. After the call the old one is not used.
    gpu: *const fn (s: *anyopaque, gpu: ?*const Gpu) callconv(.c) void,
    /// For the wake of the GPU service. 1: the ticket was one of an upload, else 0.
    gpu_answer: *const fn (s: *anyopaque, ticket: u64) callconv(.c) u32,
    frame: *const fn (s: *anyopaque, list_bytes: u64) callconv(.c) void,
    /// `now_ns`: the time of the frame, the words 4 and 5 of the fixed block.
    audio_state: *const fn (s: *anyopaque, now_ns: u64, out: *[5]u32) callconv(.c) void,
    /// 1: the app is hidden. Its sound fades out, unless a bus plays while hidden. 0: it is shown.
    hide: *const fn (s: *anyopaque, hidden: u32) callconv(.c) void,
    /// What the system does with the sound: 0 takes it away, as for a phone call, 1 gives it back,
    /// 2 has another device. Desktop hosts do not need it.
    audio: *const fn (s: *anyopaque, what: u32) callconv(.c) void,
    /// Wait until the saves that were asked for are on the disk, at most `ms`. 1 when they are.
    flush: *const fn (s: *anyopaque, ms: u32) callconv(.c) u32,
    /// `boink dev` has new files: a path in `assets/` on each line. 1: a task of the app takes them. 0:
    /// the host must start the app again.
    changed: *const fn (s: *anyopaque, paths: [*]const u8, paths_len: usize) callconv(.c) u32,
    /// For spec hosts. 1: jobs wait and do not start, until 0.
    hold: *const fn (s: *anyopaque, held: u32) callconv(.c) void,
};
