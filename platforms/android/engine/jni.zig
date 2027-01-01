//! The JNI bridge of the Android host (experiments/skip-cross-compile PLAN.md A7, DESIGN-android-host.md 2).
//!
//! `JNI_OnLoad` registers the natives of `dev.boink.host.BoinkEngine` (RegisterNatives, no
//! `Java_` exports) and defines the `boink_host_*` callbacks of boink_engine.h.
//!
//! Rules (PLAN.md risk 4):
//! - Input arrays are copied into native scratch before the engine runs and freed after it.
//! - `ops`, `arena`, `render`, `checkReport` return new Java arrays: no native memory outlives the call.
//! - No callback calls Java: logs and effects go to a native queue, and the entry flushes it
//!   after the engine returned, on the JNI thread's own stack. So a task's fiber never reaches
//!   JNI, and `now` reads a native clock. Only `boink_host_work_wake` (a worker thread with a
//!   normal stack) attaches and calls Java.
//! - The thread that draws texts has a normal stack too. It attaches at its first call (`threadEnv`).
const std = @import("std");
const builtin = @import("builtin");
const c = @import("jni_c");
const jar = @import("jar");
const anim = @import("anim");

const android = builtin.abi.isAndroid();

/// As in root.zig.
pub const std_options: std.Options = if (android) .{ .signal_stack_size = null, .allow_stack_tracing = false, .networking = false } else .{};

extern fn malloc(n: usize) ?[*]u8;
extern fn realloc(p: ?*anyopaque, n: usize) ?*anyopaque;
extern fn free(p: ?*anyopaque) void;
extern fn abort() noreturn;
extern fn write(fd: c_int, p: [*]const u8, n: usize) isize;
extern fn clock_gettime(clk: c_int, ts: *Timespec) c_int;
extern fn pread64(fd: c_int, p: [*]u8, n: usize, at: i64) isize;
extern fn close(fd: c_int) c_int;
extern fn pthread_key_create(key: *c_uint, destroy: ?*const fn (?*anyopaque) callconv(.c) void) c_int;
extern fn pthread_setspecific(key: c_uint, value: ?*const anyopaque) c_int;
extern fn __android_log_write(prio: c_int, tag: [*:0]const u8, text: [*:0]const u8) c_int;

const Timespec = extern struct { sec: i64, nsec: i64 };
const CLOCK_REALTIME = 0;
const CLOCK_MONOTONIC = 1;

// The callbacks' prototypes are the header's.
comptime {
    for (.{ "boink_host_log", "boink_host_now", "boink_host_fatal", "boink_host_http_start", "boink_host_http_cancel", "boink_host_work_wake", "boink_host_frame_now", "boink_host_storage_write", "boink_host_save", "boink_host_pointer", "boink_host_clipboard" }) |n| {
        if (@TypeOf(@field(c, n)) != @TypeOf(@field(@This(), n))) @compileError(n ++ ": not the prototype of boink_engine.h");
    }
    if (@sizeOf(c.boink_op) != 48 or @alignOf(c.boink_op) != 8 or @offsetOf(c.boink_op, "block") != 40) @compileError("op ABI");
}

// ---------------------------------------------------------------- state (main thread)

var vm: [*c]c.JavaVM = null;
var cls: c.jclass = null;
var m_log: c.jmethodID = null;
var m_effect: c.jmethodID = null;
var m_wake: c.jmethodID = null;
/// The depth of engine entries on this thread: callbacks inside queue, the outermost flushes.
var depth: u32 = 0;
/// boink_host_now: a fixed time (tests), or the wall clock when negative.
var fixed_now: i64 = -1;

/// One queued call to Kotlin: kind 0 is a log line (`id` the level), else an effect kind of BoinkEngine.kt.
const Item = struct { kind: i32, id: u64, a: []u8, b: []u8 };
var items: [*]Item = undefined;
var n_items: usize = 0;
var cap_items: usize = 0;

/// Effect kinds (BoinkEngine.EFFECT_*).
const HTTP_START = 1;
const HTTP_CANCEL = 2;
const STORAGE_WRITE = 3;
const STORAGE_REMOVE = 4;
const SAVE = 5;
const POINTER = 6;
const AUDIO_OPEN = 7;
const RUMBLE = 8;
const FOCUS = 9;
const SOCKET = 10;
const CLIPBOARD_READ = 11;
const CLIPBOARD_WRITE = 12;
comptime {
    const kinds = [_]u6{ HTTP_START, HTTP_CANCEL, STORAGE_WRITE, STORAGE_REMOVE, SAVE, POINTER, AUDIO_OPEN, RUMBLE, FOCUS, SOCKET, CLIPBOARD_READ, CLIPBOARD_WRITE };
    var seen: u64 = 0;
    for (kinds) |k| seen |= 1 << k;
    if (@popCount(seen) != kinds.len) @compileError("two effect kinds have the same number");
}

fn dup(p: ?[*]const u8, n: usize) []u8 {
    if (n == 0) return &.{};
    const m = malloc(n) orelse oom();
    @memcpy(m[0..n], p.?[0..n]);
    return m[0..n];
}

fn release(s: []u8) void {
    if (s.len > 0) free(s.ptr);
}

fn push(kind: i32, id: u64, a: []u8, b: []u8) void {
    if (n_items == cap_items) {
        const cap = if (cap_items == 0) 16 else cap_items * 2;
        const p = realloc(if (cap_items == 0) null else @ptrCast(items), cap * @sizeOf(Item)) orelse oom();
        items = @ptrCast(@alignCast(p));
        cap_items = cap;
    }
    items[n_items] = .{ .kind = kind, .id = id, .a = a, .b = b };
    n_items += 1;
}

fn oom() noreturn {
    const msg = "boink: no memory in the JNI bridge";
    boink_host_fatal(msg.ptr, msg.len);
}

// ---------------------------------------------------------------- callbacks of the engine

pub export fn boink_host_log(level: u32, msg: [*c]const u8, len: usize) void {
    push(0, level, dup(msg, len), &.{});
}

pub export fn boink_host_now() i64 {
    if (fixed_now >= 0) return fixed_now;
    var ts: Timespec = undefined;
    _ = clock_gettime(CLOCK_REALTIME, &ts);
    return ts.sec * 1000 + @divTrunc(ts.nsec, 1_000_000);
}

pub export fn boink_host_fatal(msg: [*c]const u8, len: usize) noreturn {
    // Native only: Java may not be reachable (a fiber, a pending exception, no memory).
    var buf: [1024:0]u8 = undefined;
    const n = @min(len, buf.len);
    if (n > 0) @memcpy(buf[0..n], msg[0..n]);
    buf[n] = 0;
    if (android) {
        _ = __android_log_write(7, "Boink", &buf);
    } else {
        _ = write(2, &buf, n);
        _ = write(2, "\n", 1);
    }
    abort();
}

pub export fn boink_host_http_start(id: u32, req: [*c]const u8, req_len: usize, body: [*c]const u8, body_len: usize) void {
    push(HTTP_START, id, dup(req, req_len), dup(body, body_len));
}

pub export fn boink_host_http_cancel(id: u32) void {
    push(HTTP_CANCEL, id, &.{}, &.{});
}

pub export fn boink_host_storage_write(key: [*c]const u8, key_len: usize, value: [*c]const u8, value_len: usize, present: u32) void {
    push(if (present != 0) STORAGE_WRITE else STORAGE_REMOVE, 0, dup(key, key_len), dup(value, value_len));
}

pub export fn boink_host_save(id: u32, name: [*c]const u8, name_len: usize, body: [*c]const u8, body_len: usize, path: [*c]const u8, path_len: usize) void {
    push(SAVE, id, dup(name, name_len), if (path_len > 0) dup(path, path_len) else dup(body, body_len));
}

pub export fn boink_host_pointer(what: u32, id: u64) void {
    push(POINTER, (@as(u64, what) << 56) | (id & 0x00ff_ffff_ffff_ffff), &.{}, &.{});
}

/// Kinds 40 and 41 (core Clipboard): Kotlin's ClipboardManager is not reached from a fiber, so the call is an
/// effect and Kotlin answers with `clipboardDone` in a turn of its own (status 0: later).
pub export fn boink_host_clipboard(id: u32, op: u32, text: [*c]const u8, text_len: usize, _: [*c][*c]const u8, _: [*c]usize) u32 {
    if (op == 1) push(CLIPBOARD_WRITE, id, dup(text, text_len), &.{}) else push(CLIPBOARD_READ, id, &.{}, &.{});
    return 0;
}

/// The time of an arrival turn: the clock of `System.nanoTime` and of Choreographer's frame times.
pub export fn boink_host_frame_now() u64 {
    var ts: Timespec = undefined;
    _ = clock_gettime(CLOCK_MONOTONIC, &ts);
    return @intCast(ts.sec * std.time.ns_per_s + ts.nsec);
}

/// A worker thread (a normal stack): attach if needed, ask Kotlin to post workDone, detach again.
pub export fn boink_host_work_wake() void {
    const v = vm orelse return;
    var env: [*c]c.JNIEnv = null;
    var attached = false;
    if (v.*.*.GetEnv.?(v, @ptrCast(&env), c.JNI_VERSION_1_6) == c.JNI_EDETACHED) {
        if (v.*.*.AttachCurrentThread.?(v, @ptrCast(&env), null) != c.JNI_OK) return;
        attached = true;
    }
    env.*.*.CallStaticVoidMethodA.?(env, cls, m_wake, null);
    if (env.*.*.ExceptionCheck.?(env) != 0) env.*.*.ExceptionClear.?(env);
    if (attached) _ = v.*.*.DetachCurrentThread.?(v);
}

// ---------------------------------------------------------------- entries

fn enter() void {
    depth += 1;
}

/// After the engine returned: the outermost entry calls Kotlin for each queued item, in order.
fn leave(env: [*c]c.JNIEnv) void {
    depth -= 1;
    if (depth != 0) return;
    // Take the queue: a Kotlin callback may run another entry, which has its own queue.
    const list = items;
    const n = n_items;
    const cap = cap_items;
    n_items = 0;
    cap_items = 0;
    var failed = false;
    for (list[0..n]) |it| {
        if (!failed) {
            const a = bytesOut(env, it.a);
            const b = bytesOut(env, it.b);
            if (env.*.*.ExceptionCheck.?(env) != 0) {
                failed = true;
            } else if (it.kind == 0) {
                var args = [_]c.jvalue{ .{ .i = @intCast(it.id) }, .{ .l = a } };
                env.*.*.CallStaticVoidMethodA.?(env, cls, m_log, &args);
            } else {
                var args = [_]c.jvalue{ .{ .i = it.kind }, .{ .j = @bitCast(it.id) }, .{ .l = a }, .{ .l = b } };
                env.*.*.CallStaticVoidMethodA.?(env, cls, m_effect, &args);
            }
            if (a != null) env.*.*.DeleteLocalRef.?(env, a);
            if (b != null) env.*.*.DeleteLocalRef.?(env, b);
            // A Kotlin exception stays pending and ends the flush: the native method returns into it.
            if (env.*.*.ExceptionCheck.?(env) != 0) failed = true;
        }
        release(it.a);
        release(it.b);
    }
    if (cap > 0) {
        if (cap_items == 0) {
            items = list;
            cap_items = cap;
        } else free(@ptrCast(list));
    }
}

/// An owned copy of a Java array (freed by the caller after the engine call).
fn bytesIn(env: [*c]c.JNIEnv, arr: c.jbyteArray) []u8 {
    if (arr == null) return &.{};
    const n: usize = @intCast(env.*.*.GetArrayLength.?(env, arr));
    if (n == 0) return &.{};
    const m = malloc(n) orelse oom();
    env.*.*.GetByteArrayRegion.?(env, arr, 0, @intCast(n), @ptrCast(m));
    return m[0..n];
}

fn tooBig(env: [*c]c.JNIEnv) c.jbyteArray {
    _ = env.*.*.ThrowNew.?(env, env.*.*.FindClass.?(env, "java/lang/OutOfMemoryError"), "boink: an engine buffer over 2 GiB");
    return null;
}

/// A new Java array with a copy of `s`; null with a pending exception when it cannot be made.
fn bytesOut(env: [*c]c.JNIEnv, s: []const u8) c.jbyteArray {
    if (s.len > std.math.maxInt(c.jsize)) return tooBig(env);
    const arr = env.*.*.NewByteArray.?(env, @intCast(s.len));
    if (arr == null) return null;
    if (s.len > 0) env.*.*.SetByteArrayRegion.?(env, arr, 0, @intCast(s.len), @ptrCast(s.ptr));
    return arr;
}

fn jStart(env: [*c]c.JNIEnv, _: c.jclass, flags: c.jbyteArray, options: c.jint) callconv(.c) void {
    const f = bytesIn(env, flags);
    defer release(f);
    enter();
    c.boink_engine_start(f.ptr, f.len, @bitCast(options));
    leave(env);
}

fn jDispatch(env: [*c]c.JNIEnv, _: c.jclass, block: c.jlong, handler: c.jint, data: c.jbyteArray) callconv(.c) c.jint {
    const d = bytesIn(env, data);
    defer release(d);
    enter();
    const r = c.boink_engine_dispatch(@bitCast(block), @bitCast(handler), d.ptr, d.len);
    leave(env);
    return @bitCast(r);
}

fn jFire(env: [*c]c.JNIEnv, _: c.jclass, block: c.jlong, sub: c.jint, data: c.jbyteArray) callconv(.c) c.jint {
    const d = bytesIn(env, data);
    defer release(d);
    enter();
    const r = c.boink_engine_fire(@bitCast(block), @bitCast(sub), d.ptr, d.len);
    leave(env);
    return @bitCast(r);
}

fn jTimer(env: [*c]c.JNIEnv, _: c.jclass, id: c.jint, now: c.jlong) callconv(.c) c.jint {
    enter();
    const r = c.boink_engine_timer(@bitCast(id), now);
    leave(env);
    return @bitCast(r);
}

fn jLeft(env: [*c]c.JNIEnv, _: c.jclass, block: c.jlong) callconv(.c) c.jint {
    enter();
    const r = c.boink_engine_left(@bitCast(block));
    leave(env);
    return @bitCast(r);
}

/// A lazy each (WN8): mount the places `[start, end)` of slot `slot` of block `block` (a window move).
fn jLazyRange(env: [*c]c.JNIEnv, _: c.jclass, block: c.jlong, slot: c.jint, start: c.jint, end: c.jint, view: c.jint) callconv(.c) void {
    enter();
    c.boink_engine_lazy_range(@bitCast(block), @bitCast(slot), @bitCast(start), @bitCast(end), @bitCast(view));
    leave(env);
}

/// A lazy each (WN8): the block handle of the row that holds the focus, or BOINK_NONE.
fn jLazyPin(env: [*c]c.JNIEnv, _: c.jclass, block: c.jlong, slot: c.jint, row: c.jlong) callconv(.c) void {
    enter();
    c.boink_engine_lazy_pin(@bitCast(block), @bitCast(slot), @bitCast(row));
    leave(env);
}

/// A lazy each (WN8): the place of the row with key `key`, or BOINK_NONE.
fn jLazyFind(env: [*c]c.JNIEnv, _: c.jclass, block: c.jlong, slot: c.jint, key: c.jbyteArray) callconv(.c) c.jint {
    const k = bytesIn(env, key);
    defer release(k);
    enter();
    const r = c.boink_engine_lazy_find(@bitCast(block), @bitCast(slot), k.ptr, k.len);
    leave(env);
    return @bitCast(r);
}

/// The next ask of the last turn (boink_engine_ask): the kind in the first byte, then its text; empty when
/// there is none. The text of a navigation (kinds 1 to 3) is the index of the entry after it, a newline and its
/// URL; of a tab change (7, NV11) the new tab, a newline and the URL of its top entry. The host answers the
/// navigations, the tab changes, 4 (`Router.load!`) and 6 (`ctx.scroll_to!`) and drops the others.
fn jAsk(env: [*c]c.JNIEnv, _: c.jclass) callconv(.c) c.jbyteArray {
    var from: u32 = 0;
    var to: u32 = 0;
    var text: [*c]const u8 = null;
    var len: usize = 0;
    const kind = c.boink_engine_ask(&from, &to, &text, &len);
    if (kind == 0) return bytesOut(env, &.{});
    var head: [16]u8 = undefined;
    const lead: []const u8 = if ((kind >= 1 and kind <= 3) or kind == 7) std.fmt.bufPrint(&head, "{d}\n", .{to}) catch unreachable else "";
    const m = malloc(len + lead.len + 1) orelse oom();
    defer free(m);
    m[0] = @intCast(kind);
    @memcpy(m[1 .. 1 + lead.len], lead);
    if (len > 0) @memcpy(m[1 + lead.len .. len + lead.len + 1], text[0..len]);
    return bytesOut(env, m[0 .. len + lead.len + 1]);
}

/// The host's own Back (n -1) or n entries along the history: 1 when it moved or the move is held.
fn jNavGo(env: [*c]c.JNIEnv, _: c.jclass, n: c.jint) callconv(.c) c.jint {
    enter();
    const r = c.boink_engine_nav_go(n);
    leave(env);
    return @bitCast(r);
}

/// The host's own push (a restored stack, a link while the app runs).
fn jNavPush(env: [*c]c.JNIEnv, _: c.jclass, url: c.jbyteArray) callconv(.c) void {
    const u = bytesIn(env, url);
    defer release(u);
    enter();
    c.boink_engine_nav_push(u.ptr, u.len);
    leave(env);
}

/// The host's own replace (the first entry of a restored stack).
fn jNavReplace(env: [*c]c.JNIEnv, _: c.jclass, url: c.jbyteArray) callconv(.c) void {
    const u = bytesIn(env, url);
    defer release(u);
    enter();
    c.boink_engine_nav_replace(u.ptr, u.len);
    leave(env);
}

/// The system opened the app with a link (a route).
fn jNavLink(env: [*c]c.JNIEnv, _: c.jclass, url: c.jbyteArray) callconv(.c) void {
    const u = bytesIn(env, url);
    defer release(u);
    enter();
    c.boink_engine_nav_link(u.ptr, u.len);
    leave(env);
}

/// NV11: the host's own selection of tab k (the tab bar): 1 when the active tab changed.
fn jNavTab(env: [*c]c.JNIEnv, _: c.jclass, k: c.jint) callconv(.c) c.jint {
    enter();
    const r = c.boink_engine_nav_tab(@bitCast(k));
    leave(env);
    return @bitCast(r);
}

/// What a system Back does now: 0 the app leaves, 1 one entry back is free, 2 a leave guard holds it. Read only.
fn jNavBack(_: [*c]c.JNIEnv, _: c.jclass) callconv(.c) c.jint {
    return @bitCast(c.boink_engine_nav_back());
}

fn jHttpDone(env: [*c]c.JNIEnv, _: c.jclass, id: c.jint, status: c.jint, head: c.jbyteArray, body: c.jbyteArray) callconv(.c) void {
    if (status < 0 or status > 0xffff) {
        _ = env.*.*.ThrowNew.?(env, env.*.*.FindClass.?(env, "java/lang/IllegalArgumentException"), "boink: an HTTP status is 0 to 65535");
        return;
    }
    const h = bytesIn(env, head);
    defer release(h);
    const b = bytesIn(env, body);
    defer release(b);
    enter();
    c.boink_engine_http_done(@bitCast(id), @intCast(status), h.ptr, h.len, b.ptr, b.len);
    leave(env);
}

fn jSocket(env: [*c]c.JNIEnv, _: c.jclass, id: c.jint, what: c.jint, num: c.jlong, bytes: c.jbyteArray) callconv(.c) void {
    const b = bytesIn(env, bytes);
    defer release(b);
    enter();
    c.boink_engine_socket(@bitCast(id), @bitCast(what), @bitCast(num), b.ptr, b.len);
    leave(env);
}

fn jSaveDone(env: [*c]c.JNIEnv, _: c.jclass, id: c.jint, status: c.jint, where: c.jbyteArray) callconv(.c) void {
    if (status < 0 or status > 0xffff) {
        _ = env.*.*.ThrowNew.?(env, env.*.*.FindClass.?(env, "java/lang/IllegalArgumentException"), "boink: a save status is 0 to 65535");
        return;
    }
    const w = bytesIn(env, where);
    defer release(w);
    enter();
    c.boink_engine_save_done(@bitCast(id), @intCast(status), w.ptr, w.len);
    leave(env);
}

fn jClipboardDone(env: [*c]c.JNIEnv, _: c.jclass, id: c.jint, status: c.jint, text: c.jbyteArray) callconv(.c) void {
    if (status < 0 or status > 0xffff) {
        _ = env.*.*.ThrowNew.?(env, env.*.*.FindClass.?(env, "java/lang/IllegalArgumentException"), "boink: a clipboard status is 0 to 65535");
        return;
    }
    const t = bytesIn(env, text);
    defer release(t);
    enter();
    c.boink_engine_clipboard_done(@bitCast(id), @intCast(status), t.ptr, t.len);
    leave(env);
}

fn jWorkDone(env: [*c]c.JNIEnv, _: c.jclass) callconv(.c) void {
    enter();
    c.boink_engine_work_done();
    leave(env);
}

// ---------------------------------------------------------------- GPU surfaces (GPU14)

// The ANativeWindow of a `gpu-surface`'s Surface (libandroid, looked up at the first call, so
// the library has no new NEEDED entry). Off Android (JVM tests) there is none: 0.
extern fn dlopen(path: [*:0]const u8, flags: c_int) ?*anyopaque;
extern fn dlsym(lib: *anyopaque, name: [*:0]const u8) ?*anyopaque;
const FromSurface = *const fn ([*c]c.JNIEnv, c.jobject) callconv(.c) ?*anyopaque;
const Release = *const fn (*anyopaque) callconv(.c) void;
var from_surface: ?FromSurface = null;
var window_release: ?Release = null;

fn windowFns() bool {
    if (from_surface != null) return true;
    if (!android) return false;
    const h = dlopen("libandroid.so", 2) orelse return false; // RTLD_NOW
    from_surface = @ptrCast(@alignCast(dlsym(h, "ANativeWindow_fromSurface") orelse return false));
    window_release = @ptrCast(@alignCast(dlsym(h, "ANativeWindow_release") orelse return false));
    return true;
}

/// The ANativeWindow of `surface` (an android.view.Surface), with a reference that `gpuRelease`
/// drops; 0 when there is none.
fn jGpuWindow(env: [*c]c.JNIEnv, _: c.jclass, surface: c.jobject) callconv(.c) c.jlong {
    if (surface == null or !windowFns()) return 0;
    const w = from_surface.?(env, surface) orelse return 0;
    return @bitCast(@intFromPtr(w));
}

/// `boink_engine_gpu_surface`: `what` 0 laid out, 1 a new size, 2 it goes (the GPU thread has let
/// go of the window when it returns).
fn jGpuSurface(env: [*c]c.JNIEnv, _: c.jclass, name: c.jbyteArray, window: c.jlong, w: c.jint, h: c.jint, what: c.jint) callconv(.c) void {
    const n = bytesIn(env, name);
    defer release(n);
    enter();
    c.boink_engine_gpu_surface(n.ptr, n.len, @ptrFromInt(@as(usize, @bitCast(window))), @intCast(@max(w, 0)), @intCast(@max(h, 0)), @intCast(@max(what, 0)));
    leave(env);
}

fn jGpuRelease(_: [*c]c.JNIEnv, _: c.jclass, window: c.jlong) callconv(.c) void {
    if (window == 0 or window_release == null) return;
    window_release.?(@ptrFromInt(@as(usize, @bitCast(window))));
}

// ---------------------------------------------------------------- the parts of the host (boink_host_parts)

/// The files of the app in the APK, under `assets/app/` (apk.sh). Any thread.
const Assets = struct {
    const Manager = opaque {};
    const Asset = opaque {};
    /// `AASSET_MODE_RANDOM`.
    const random = 1;
    const seek_set = 0;
    const prefix = "app/";

    /// The functions of libandroid that are used here.
    const Lib = struct {
        AAssetManager_fromJava: *const fn ([*c]c.JNIEnv, c.jobject) callconv(.c) ?*Manager,
        AAssetManager_open: *const fn (*Manager, [*:0]const u8, c_int) callconv(.c) ?*Asset,
        AAsset_getLength64: *const fn (*Asset) callconv(.c) i64,
        AAsset_openFileDescriptor64: *const fn (*Asset, *i64, *i64) callconv(.c) c_int,
        AAsset_seek64: *const fn (*Asset, i64, c_int) callconv(.c) i64,
        AAsset_read: *const fn (*Asset, *anyopaque, usize) callconv(.c) c_int,
        AAsset_close: *const fn (*Asset) callconv(.c) void,

        fn load() ?Lib {
            const h = dlopen("libandroid.so", 2) orelse return null; // RTLD_NOW
            var found: Lib = undefined;
            inline for (@typeInfo(Lib).@"struct".field_names) |name| @field(found, name) = @ptrCast(@alignCast(dlsym(h, name) orelse return null));
            return found;
        }
    };

    var lib: Lib = undefined;
    var manager: *Manager = undefined;

    /// A file that the APK stores without compression has its bytes at `start` of `fd`. Another one
    /// has one position for all threads, so `lock` is around each read.
    const File = struct { fd: c_int, start: i64, len: u64, asset: ?*Asset, lock: Lock = .{} };

    fn open(_: ?*anyopaque, path: [*c]const u8, path_len: usize, len: [*c]u64) callconv(.c) ?*anyopaque {
        var name: [1024:0]u8 = undefined;
        if (prefix.len + path_len > name.len) return null;
        @memcpy(name[0..prefix.len], prefix);
        @memcpy(name[prefix.len..][0..path_len], path[0..path_len]);
        name[prefix.len + path_len] = 0;
        const asset = lib.AAssetManager_open(manager, &name, random) orelse return null;
        const file: *File = @ptrCast(@alignCast(malloc(@sizeOf(File)) orelse {
            lib.AAsset_close(asset);
            return null;
        }));
        var start: i64 = 0;
        var size: i64 = 0;
        const fd = lib.AAsset_openFileDescriptor64(asset, &start, &size);
        if (fd >= 0) {
            lib.AAsset_close(asset);
            file.* = .{ .fd = fd, .start = start, .len = @intCast(size), .asset = null };
        } else file.* = .{ .fd = -1, .start = 0, .len = @intCast(lib.AAsset_getLength64(asset)), .asset = asset };
        len.* = file.len;
        return file;
    }

    fn read(_: ?*anyopaque, handle: ?*anyopaque, at: u64, out: [*c]u8, n: usize) callconv(.c) u32 {
        const file: *File = @ptrCast(@alignCast(handle.?));
        if (at > file.len or n > file.len - at) return 0;
        var done: usize = 0;
        const asset = file.asset orelse {
            while (done < n) {
                const got = pread64(file.fd, out + done, n - done, file.start + @as(i64, @intCast(at + done)));
                if (got <= 0) return 0;
                done += @intCast(got);
            }
            return 1;
        };
        file.lock.lock();
        defer file.lock.unlock();
        if (lib.AAsset_seek64(asset, @intCast(at), seek_set) < 0) return 0;
        while (done < n) {
            const got = lib.AAsset_read(asset, out + done, n - done);
            if (got <= 0) return 0;
            done += @intCast(got);
        }
        return 1;
    }

    fn close_(_: ?*anyopaque, handle: ?*anyopaque) callconv(.c) void {
        const file: *File = @ptrCast(@alignCast(handle.?));
        if (file.asset) |a| lib.AAsset_close(a) else _ = close(file.fd);
        free(file);
    }
};

/// The JNIEnv of a native thread. The thread detaches when it ends.
fn threadEnv() ?[*c]c.JNIEnv {
    const v = vm orelse return null;
    var env: [*c]c.JNIEnv = null;
    if (v.*.*.GetEnv.?(v, @ptrCast(&env), c.JNI_VERSION_1_6) == c.JNI_OK) return env;
    if (v.*.*.AttachCurrentThread.?(v, @ptrCast(&env), null) != c.JNI_OK) return null;
    _ = pthread_setspecific(detach_key, @ptrCast(v));
    return env;
}

var detach_key: c_uint = 0;

fn detach(v: ?*anyopaque) callconv(.c) void {
    const jvm: [*c]c.JavaVM = @ptrCast(@alignCast(v.?));
    _ = jvm.*.*.DetachCurrentThread.?(jvm);
}

/// The text engine of Android (TextEngine.kt), on the thread of the engine that draws texts.
const Text = struct {
    var m_add: c.jmethodID = null;
    var m_metrics: c.jmethodID = null;
    var m_measure: c.jmethodID = null;
    var m_draw: c.jmethodID = null;

    fn find(env: [*c]c.JNIEnv) bool {
        inline for (.{ .{ &m_add, "textAdd", "([B[B)Z" }, .{ &m_metrics, "textMetrics", "([BII)J" }, .{ &m_measure, "textMeasure", "([BII[B)F" }, .{ &m_draw, "textDraw", "([BII[BFFLjava/nio/ByteBuffer;II)Z" } }) |m| {
            m[0].* = env.*.*.GetStaticMethodID.?(env, cls, m[1], m[2]);
            if (m[0].* == null) return false;
        }
        return true;
    }

    /// One call of Kotlin: its arrays go when it returns, because the thread returns to no Java.
    const Call = struct {
        env: [*c]c.JNIEnv,

        fn begin() ?Call {
            const env = threadEnv() orelse return null;
            if (env.*.*.PushLocalFrame.?(env, 4) != 0) {
                env.*.*.ExceptionClear.?(env);
                return null;
            }
            return .{ .env = env };
        }

        /// False: Kotlin or JNI threw.
        fn ok(call: Call) bool {
            const env = call.env;
            if (env.*.*.ExceptionCheck.?(env) == 0) return true;
            env.*.*.ExceptionDescribe.?(env);
            env.*.*.ExceptionClear.?(env);
            return false;
        }

        fn end(call: Call) void {
            _ = call.env.*.*.PopLocalFrame.?(call.env, null);
        }
    };

    fn add(family: [*c]const u8, family_len: usize, bytes: [*c]const u8, len: usize) callconv(.c) u32 {
        const call = Call.begin() orelse return 0;
        defer call.end();
        var args = [_]c.jvalue{ .{ .l = bytesOut(call.env, family[0..family_len]) }, .{ .l = bytesOut(call.env, bytes[0..len]) } };
        if (!call.ok()) return 0;
        const r = call.env.*.*.CallStaticBooleanMethodA.?(call.env, cls, m_add, &args);
        return @intFromBool(call.ok() and r != 0);
    }

    fn metrics(font: [*c]const c.boink_font, ascent: [*c]f32, descent: [*c]f32) callconv(.c) u32 {
        const call = Call.begin() orelse return 0;
        defer call.end();
        const f = font.*;
        var args = [_]c.jvalue{ .{ .l = bytesOut(call.env, f.family[0..f.family_len]) }, .{ .i = @bitCast(f.weight) }, .{ .i = @bitCast(f.px) } };
        if (!call.ok()) return 0;
        // Two floats in one long: the ascent is the high half.
        const both: u64 = @bitCast(call.env.*.*.CallStaticLongMethodA.?(call.env, cls, m_metrics, &args));
        if (!call.ok()) return 0;
        ascent.* = @bitCast(@as(u32, @truncate(both >> 32)));
        descent.* = @bitCast(@as(u32, @truncate(both)));
        return 1;
    }

    fn measure(font: [*c]const c.boink_font, text: [*c]const u8, len: usize, advance: [*c]f32) callconv(.c) u32 {
        const call = Call.begin() orelse return 0;
        defer call.end();
        const f = font.*;
        var args = [_]c.jvalue{ .{ .l = bytesOut(call.env, f.family[0..f.family_len]) }, .{ .i = @bitCast(f.weight) }, .{ .i = @bitCast(f.px) }, .{ .l = bytesOut(call.env, if (len == 0) &.{} else text[0..len]) } };
        if (!call.ok()) return 0;
        const r = call.env.*.*.CallStaticFloatMethodA.?(call.env, cls, m_measure, &args);
        if (!call.ok()) return 0;
        advance.* = r;
        return 1;
    }

    fn draw(font: [*c]const c.boink_font, text: [*c]const u8, len: usize, x: f32, y: f32, rgba: [*c]u8, w: u32, h: u32) callconv(.c) u32 {
        const call = Call.begin() orelse return 0;
        defer call.end();
        const f = font.*;
        const pixels = call.env.*.*.NewDirectByteBuffer.?(call.env, rgba, 4 * @as(c.jlong, w) * h);
        var args = [_]c.jvalue{ .{ .l = bytesOut(call.env, f.family[0..f.family_len]) }, .{ .i = @bitCast(f.weight) }, .{ .i = @bitCast(f.px) }, .{ .l = bytesOut(call.env, if (len == 0) &.{} else text[0..len]) }, .{ .f = x }, .{ .f = y }, .{ .l = pixels }, .{ .i = @bitCast(w) }, .{ .i = @bitCast(h) } };
        if (!call.ok()) return 0;
        const r = call.env.*.*.CallStaticBooleanMethodA.?(call.env, cls, m_draw, &args);
        return @intFromBool(call.ok() and r != 0);
    }
};

// These three come inside an entry, so they wait in the queue as the other effects do.

fn audioOpen() callconv(.c) void {
    push(AUDIO_OPEN, 0, &.{}, &.{});
}

/// `a` has the pad, the two strengths and the time, 4 bytes each.
fn rumble(pad: u32, device: u64, low: f32, high: f32, ms: u32) callconv(.c) void {
    const words = [4]u32{ pad, @bitCast(low), @bitCast(high), ms };
    push(RUMBLE, device, dup(@ptrCast(&words), @sizeOf(@TypeOf(words))), &.{});
}

fn focusAction(action: u32) callconv(.c) void {
    push(FOCUS, action, &.{}, &.{});
}

/// The id has `what` (BOINK_SOCKET_*) in its high half, `a` is `num` in 8 bytes and `b` the bytes.
fn socketAsk(id: u32, what: u32, num: u64, bytes: [*c]const u8, len: usize) callconv(.c) void {
    push(SOCKET, @as(u64, what) << 32 | id, dup(@ptrCast(&num), 8), dup(bytes, len));
}

/// `pf.WebSocket`. An app that opens one is linked with `boink_use_sockets` as a second name of this function
/// (platforms/android/apk.sh). In each other app nothing names it, and the linker drops it with the connections of the engine.
export fn boink_jni_sockets(env: [*c]c.JNIEnv, class: c.jclass) callconv(.c) void {
    if (env.*.*.RegisterNatives.?(env, class, &socket_methods, socket_methods.len) != 0) return;
    c.boink_engine_sockets(&socketAsk);
}

fn socketGlue() ?*const fn (env: [*c]c.JNIEnv, class: c.jclass) callconv(.c) void {
    const Start = ?*const fn (env: [*c]c.JNIEnv, class: c.jclass) callconv(.c) void;
    var weak = @extern(Start, .{ .name = "boink_use_sockets", .linkage = .weak, .visibility = .hidden });
    // Volatile, because the optimizer takes an extern for a function that is there.
    return @as(*volatile Start, &weak).*;
}

/// Before `start`: the files of `assets` (an AssetManager), the folder of the saves, the text engine.
/// The engine finds `boink_media_api` and `boink_gpu_api` by its weak references.
fn jHost(env: [*c]c.JNIEnv, class: c.jclass, assets: c.jobject, saves: c.jbyteArray, sockets: c.jboolean) callconv(.c) void {
    const s = bytesIn(env, saves);
    defer release(s);
    var parts = std.mem.zeroes(c.boink_host_parts);
    parts.flags = c.BOINK_HOST_PADS;
    parts.saves = if (s.len > 0) s.ptr else null;
    parts.saves_len = s.len;
    parts.audio_open = &audioOpen;
    parts.rumble = &rumble;
    parts.focus = &focusAction;
    const opener: c.boink_opener = .{ .ctx = null, .open = &Assets.open, .read = &Assets.read, .close = &Assets.close_ };
    if (android and assets != null) if (Assets.Lib.load()) |lib| {
        Assets.lib = lib;
        // The native manager lives as long as the Java object.
        if (lib.AAssetManager_fromJava(env, env.*.*.NewGlobalRef.?(env, assets))) |m| {
            Assets.manager = m;
            parts.opener = &opener;
        }
    };
    const text: c.boink_text = .{ .add = &Text.add, .metrics = &Text.metrics, .measure = &Text.measure, .draw = &Text.draw };
    if (pthread_key_create(&detach_key, &detach) == 0 and Text.find(env)) parts.text = &text else env.*.*.ExceptionClear.?(env);
    c.boink_engine_host(&parts);
    if (sockets != 0) if (socketGlue()) |start| start(env, class);
}

// ---------------------------------------------------------------- input devices and the app's life (main thread, no Roc runs)

/// `boink_engine_input`; a negative time is one that the event does not have.
fn jInput(_: [*c]c.JNIEnv, _: c.jclass, what: c.jint, id: c.jlong, x: c.jfloat, y: c.jfloat, z: c.jfloat, w: c.jfloat, time: c.jlong) callconv(.c) void {
    c.boink_engine_input(@bitCast(what), @bitCast(id), x, y, z, w, if (time < 0) std.math.maxInt(u64) else @intCast(time));
}

fn jSurfacePlace(env: [*c]c.JNIEnv, _: c.jclass, name: c.jbyteArray, x: c.jfloat, y: c.jfloat, w: c.jfloat, h: c.jfloat) callconv(.c) c.jint {
    const n = bytesIn(env, name);
    defer release(n);
    return @bitCast(c.boink_engine_surface_place(n.ptr, n.len, x, y, w, h));
}

/// Each gamepad has `pad_longs` in `ids` (device, model, event time or -1, then the buttons with the
/// family in the bits 32 to 39 and the motors in bit 40) and `pad_floats` in `axes` (left x and y,
/// right x and y, l2, r2).
fn jPads(env: [*c]c.JNIEnv, _: c.jclass, ids: c.jlongArray, axes: c.jfloatArray, count: c.jint) callconv(.c) void {
    const pad_longs = 4;
    const pad_floats = 6;
    const max_pads = 16;
    const n: usize = @intCast(std.math.clamp(count, 0, max_pads));
    var longs: [max_pads * pad_longs]c.jlong = undefined;
    var floats: [max_pads * pad_floats]c.jfloat = undefined;
    if (n > 0) {
        env.*.*.GetLongArrayRegion.?(env, ids, 0, @intCast(n * pad_longs), &longs);
        env.*.*.GetFloatArrayRegion.?(env, axes, 0, @intCast(n * pad_floats), &floats);
        if (env.*.*.ExceptionCheck.?(env) != 0) return;
    }
    var pads: [max_pads]c.boink_pad = undefined;
    for (pads[0..n], 0..) |*p, i| {
        const l = longs[i * pad_longs ..][0..pad_longs];
        const f = floats[i * pad_floats ..][0..pad_floats];
        const bits: u64 = @bitCast(l[3]);
        p.* = .{
            .device = @bitCast(l[0]),
            .model = @bitCast(l[1]),
            .time_ns = if (l[2] < 0) std.math.maxInt(u64) else @intCast(l[2]),
            .family = @as(u8, @truncate(bits >> 32)),
            .rumble = @as(u1, @truncate(bits >> 40)),
            .buttons = @truncate(bits),
            .left = .{ f[0], f[1] },
            .right = .{ f[2], f[3] },
            .l2 = f[4],
            .r2 = f[5],
        };
    }
    c.boink_engine_pads(&pads, @intCast(n));
}

fn jKeyLabels(env: [*c]c.JNIEnv, _: c.jclass, text: c.jbyteArray) callconv(.c) void {
    const t = bytesIn(env, text);
    defer release(t);
    c.boink_engine_key_labels(t.ptr, t.len);
}

fn jApp(env: [*c]c.JNIEnv, _: c.jclass, what: c.jint, ms: c.jint) callconv(.c) c.jint {
    // A failed save has a log line.
    enter();
    const r = c.boink_engine_app(@bitCast(what), @intCast(@max(ms, 0)));
    leave(env);
    return @bitCast(r);
}

// ---------------------------------------------------------------- the frame loop (main thread)

/// Bit 0: the app has a `game`; bit 1: the host asks for the next vsync.
fn jFrameState(env: [*c]c.JNIEnv, _: c.jclass) callconv(.c) c.jint {
    enter();
    const r = c.boink_engine_frame_state();
    leave(env);
    return @bitCast(r);
}

/// A vsync turn at `now` that draws for `present` (`System.nanoTime` base).
fn jFrameVsync(env: [*c]c.JNIEnv, _: c.jclass, now: c.jlong, present: c.jlong, scale: c.jfloat) callconv(.c) void {
    enter();
    c.boink_engine_frame_vsync(@intCast(@max(now, 0)), @intCast(@max(present, 0)), scale);
    leave(env);
}

fn jFrameVisible(env: [*c]c.JNIEnv, _: c.jclass, on: c.jint) callconv(.c) void {
    enter();
    c.boink_engine_frame_visible(@intCast(@max(on, 0)));
    leave(env);
}

fn jOps(env: [*c]c.JNIEnv, _: c.jclass) callconv(.c) c.jbyteArray {
    var n: usize = 0;
    const p = c.boink_engine_ops(&n);
    // Check before the multiplication: count x 48 must fit a Java array.
    const size = @sizeOf(c.boink_op);
    if (n > @as(usize, std.math.maxInt(c.jsize)) / size) return tooBig(env);
    if (n == 0) return bytesOut(env, &.{});
    return bytesOut(env, @as([*]const u8, @ptrCast(p))[0 .. n * size]);
}

fn jArena(env: [*c]c.JNIEnv, _: c.jclass) callconv(.c) c.jbyteArray {
    var n: usize = 0;
    const p = c.boink_engine_arena(&n);
    return bytesOut(env, if (n == 0) &.{} else p[0..n]);
}

fn jClear(_: [*c]c.JNIEnv, _: c.jclass) callconv(.c) void {
    c.boink_engine_ops_clear();
}

fn jRender(env: [*c]c.JNIEnv, _: c.jclass) callconv(.c) c.jbyteArray {
    var n: usize = 0;
    enter();
    const p = c.boink_engine_render(&n);
    const out = bytesOut(env, if (n == 0) &.{} else p[0..n]);
    leave(env);
    return out;
}

fn jCheckReport(env: [*c]c.JNIEnv, _: c.jclass) callconv(.c) c.jbyteArray {
    var n: usize = 0;
    const p = c.boink_engine_check_report(&n);
    return bytesOut(env, if (n == 0) &.{} else p[0..n]);
}

fn jDeinit(env: [*c]c.JNIEnv, _: c.jclass) callconv(.c) void {
    enter();
    c.boink_engine_deinit();
    leave(env);
}

/// The storage put of one entry (boink_engine_storage_put): before `start`, on the main thread.
fn jStoragePut(env: [*c]c.JNIEnv, _: c.jclass, area: c.jint, key: c.jbyteArray, value: c.jbyteArray) callconv(.c) void {
    if (area < 0 or area > 1) {
        _ = env.*.*.ThrowNew.?(env, env.*.*.FindClass.?(env, "java/lang/IllegalArgumentException"), "boink: a storage area is 0 or 1");
        return;
    }
    const k = bytesIn(env, key);
    defer release(k);
    const v = bytesIn(env, value);
    defer release(v);
    enter();
    c.boink_engine_storage_put(@intCast(area), k.ptr, k.len, v.ptr, v.len);
    leave(env);
}

// ---------------------------------------------------------------- the cookie jar (F12)

/// malloc as an allocator: this library links no libc of its own, so `std.heap.c_allocator` is not there.
const malloc_vtable: std.mem.Allocator.VTable = .{ .alloc = mallocAlloc, .resize = std.mem.Allocator.noResize, .remap = std.mem.Allocator.noRemap, .free = mallocFree };
const malloc_allocator: std.mem.Allocator = .{ .ptr = undefined, .vtable = &malloc_vtable };

fn mallocAlloc(_: *anyopaque, len: usize, alignment: std.mem.Alignment, _: usize) ?[*]u8 {
    if (alignment.toByteUnits() > 16) return null;
    return malloc(@max(len, 1));
}

fn mallocFree(_: *anyopaque, memory: []u8, _: std.mem.Alignment, _: usize) void {
    free(memory.ptr);
}

/// A futex mutex (the one of hostlib/io/completion.zig): the jar natives run on any thread.
const Lock = struct {
    state: std.atomic.Value(u32) = .init(0),

    fn lock(m: *Lock) void {
        if (m.state.cmpxchgStrong(0, 1, .acquire, .monotonic) == null) return;
        while (m.state.swap(2, .acquire) != 0) {
            _ = std.os.linux.futex_4arg(&m.state.raw, .{ .cmd = .WAIT, .private = true }, 2, null);
        }
    }

    fn unlock(m: *Lock) void {
        if (m.state.swap(0, .release) == 2) {
            _ = std.os.linux.futex_3arg(&m.state.raw, .{ .cmd = .WAKE, .private = true }, 1);
        }
    }
};

var jar_lock: Lock = .{};
/// The run's jar, under `jar_lock`.
var the_jar: jar.Jar = .init(malloc_allocator);

/// A copy of a Java array in malloc memory; null with an exception pending when it cannot be made (no abort).
fn bytesInTry(env: [*c]c.JNIEnv, arr: c.jbyteArray) ?[]u8 {
    if (arr == null) return &.{};
    const n: usize = @intCast(env.*.*.GetArrayLength.?(env, arr));
    if (n == 0) return &.{};
    const m = malloc(n) orelse {
        throwOom(env);
        return null;
    };
    env.*.*.GetByteArrayRegion.?(env, arr, 0, @intCast(n), @ptrCast(m));
    if (env.*.*.ExceptionCheck.?(env) != 0) {
        free(m);
        return null;
    }
    return m[0..n];
}

fn throwOom(env: [*c]c.JNIEnv) void {
    if (env.*.*.ExceptionCheck.?(env) != 0) return;
    const k = env.*.*.FindClass.?(env, "java/lang/OutOfMemoryError");
    if (k != null) _ = env.*.*.ThrowNew.?(env, k, "boink: no memory for the cookie jar");
}

/// The `Cookie` header for `url` at Unix time `now` (seconds), or null when no cookie applies.
fn jCookieHeader(env: [*c]c.JNIEnv, _: c.jclass, url: c.jbyteArray, now: c.jlong) callconv(.c) c.jbyteArray {
    if (env.*.*.ExceptionCheck.?(env) != 0) return null;
    const u = bytesInTry(env, url) orelse return null;
    defer release(u);
    jar_lock.lock();
    const got = the_jar.header(malloc_allocator, u, now) catch {
        jar_lock.unlock();
        throwOom(env);
        return null;
    };
    jar_lock.unlock();
    const h = got orelse return null;
    defer malloc_allocator.free(h);
    return bytesOut(env, h);
}

/// Keeps (or refuses) the cookie of one `Set-Cookie` value that `url` sent.
fn jCookieStore(env: [*c]c.JNIEnv, _: c.jclass, url: c.jbyteArray, set_cookie: c.jbyteArray, now: c.jlong) callconv(.c) void {
    if (env.*.*.ExceptionCheck.?(env) != 0) return;
    const u = bytesInTry(env, url) orelse return;
    defer release(u);
    const sc = bytesInTry(env, set_cookie) orelse return;
    defer release(sc);
    jar_lock.lock();
    the_jar.set(u, sc, now) catch {
        jar_lock.unlock();
        throwOom(env);
        return;
    };
    jar_lock.unlock();
}

fn jCookieClear(_: [*c]c.JNIEnv, _: c.jclass) callconv(.c) void {
    jar_lock.lock();
    defer jar_lock.unlock();
    the_jar.clear();
}

// ---------------------------------------------------------------- the animation specs (AN5)

/// `boink_anim_parse` for the OS `os`: null when the spec has no part for it, else the floats of
/// hostlib/anim/boink_anim.h; a spec that does not play gives one float, the negative reason code
/// (a valid list has at least 28 floats). The parse needs 160 KiB of this thread's stack: the
/// caller is the main thread of Android (8 MiB) or a JVM thread (at least 512 KiB).
fn jAnimParse(env: [*c]c.JNIEnv, _: c.jclass, text: c.jbyteArray, os: c.jint) callconv(.c) c.jfloatArray {
    const t = bytesInTry(env, text) orelse return null;
    defer release(t);
    var out: [anim.MAX_FLOATS]f32 = undefined;
    const got = anim.parse(t, if (os < 0) 2 else @intCast(os), &out);
    if (got == 0) return null;
    var one = [1]f32{@floatFromInt(got)};
    const list: []const f32 = if (got < 0) &one else out[0..@intCast(got)];
    const arr = env.*.*.NewFloatArray.?(env, @intCast(list.len));
    if (arr == null) return null;
    env.*.*.SetFloatArrayRegion.?(env, arr, 0, @intCast(list.len), list.ptr);
    return arr;
}

/// The fixed ASCII text of a reason code of `jAnimParse` (`boink_anim_reason`).
fn jAnimReason(env: [*c]c.JNIEnv, _: c.jclass, code: c.jint) callconv(.c) c.jbyteArray {
    return bytesOut(env, std.mem.span(anim.boink_anim_reason(code)));
}

// ---------------------------------------------------------------- dev mode (`boink dev`)

/// 1 when dev mode is on (after `start`).
fn jDevOn(_: [*c]c.JNIEnv, _: c.jclass) callconv(.c) c.jint {
    return @bitCast(c.boink_engine_dev_on());
}

/// 0 nothing; 1 new markup swapped in (apply the batch); 2 save (`devSave`), then quit.
fn jDevPoll(env: [*c]c.JNIEnv, _: c.jclass) callconv(.c) c.jint {
    enter();
    const r = c.boink_engine_dev_poll();
    leave(env);
    return @bitCast(r);
}

/// Save the model for the next build; `where` is the window's frame, empty on Android.
fn jDevSave(env: [*c]c.JNIEnv, _: c.jclass, where: c.jbyteArray) callconv(.c) void {
    const w = bytesIn(env, where);
    defer release(w);
    enter();
    c.boink_engine_dev_save(w.ptr, w.len);
    leave(env);
}

/// The build error to show, as the last `devPoll` read it (empty: none).
fn jDevError(env: [*c]c.JNIEnv, _: c.jclass) callconv(.c) c.jbyteArray {
    var n: usize = 0;
    const p = c.boink_engine_dev_error(&n);
    return bytesOut(env, if (n == 0) &.{} else p[0..n]);
}

fn jClock(_: [*c]c.JNIEnv, _: c.jclass, ms: c.jlong) callconv(.c) void {
    fixed_now = ms;
}

fn native(comptime name: [:0]const u8, comptime sig: [:0]const u8, f: anytype) c.JNINativeMethod {
    return .{ .name = @constCast(name.ptr), .signature = @constCast(sig.ptr), .fnPtr = @ptrCast(@constCast(f)) };
}

pub const methods = [_]c.JNINativeMethod{
    native("start", "([BI)V", &jStart),
    native("dispatch", "(JI[B)I", &jDispatch),
    native("fire", "(JI[B)I", &jFire),
    native("timer", "(IJ)I", &jTimer),
    native("left", "(J)I", &jLeft),
    native("httpDone", "(II[B[B)V", &jHttpDone),
    native("saveDone", "(II[B)V", &jSaveDone),
    native("clipboardDone", "(II[B)V", &jClipboardDone),
    native("workDone", "()V", &jWorkDone),
    native("lazyRange", "(JIIII)V", &jLazyRange),
    native("lazyPin", "(JIJ)V", &jLazyPin),
    native("lazyFind", "(JI[B)I", &jLazyFind),
    native("navGo", "(I)I", &jNavGo),
    native("navPush", "([B)V", &jNavPush),
    native("navReplace", "([B)V", &jNavReplace),
    native("navLink", "([B)V", &jNavLink),
    native("navTab", "(I)I", &jNavTab),
    native("navBack", "()I", &jNavBack),
    native("ask", "()[B", &jAsk),
    native("ops", "()[B", &jOps),
    native("arena", "()[B", &jArena),
    native("clear", "()V", &jClear),
    native("render", "()[B", &jRender),
    native("checkReport", "()[B", &jCheckReport),
    native("deinit", "()V", &jDeinit),
    native("clock", "(J)V", &jClock),
    native("storagePut", "(I[B[B)V", &jStoragePut),
    native("cookieHeader", "([BJ)[B", &jCookieHeader),
    native("cookieStore", "([B[BJ)V", &jCookieStore),
    native("cookieClear", "()V", &jCookieClear),
    native("animParse", "([BI)[F", &jAnimParse),
    native("animReason", "(I)[B", &jAnimReason),
    native("gpuWindow", "(Ljava/lang/Object;)J", &jGpuWindow),
    native("gpuSurface", "([BJIII)V", &jGpuSurface),
    native("gpuRelease", "(J)V", &jGpuRelease),
    native("host", "(Ljava/lang/Object;[BZ)V", &jHost),
    native("input", "(IJFFFFJ)V", &jInput),
    native("surfacePlace", "([BFFFF)I", &jSurfacePlace),
    native("pads", "([J[FI)V", &jPads),
    native("keyLabels", "([B)V", &jKeyLabels),
    native("app", "(II)I", &jApp),
    native("frameState", "()I", &jFrameState),
    native("frameVsync", "(JJF)V", &jFrameVsync),
    native("frameVisible", "(I)V", &jFrameVisible),
};

const socket_methods = [_]c.JNINativeMethod{native("socket", "(IIJ[B)V", &jSocket)};

/// The natives of dev mode, registered apart: only the debug host calls them, and a class that
/// does not declare them (or lost them to R8) still loads the others.
pub const dev_methods = [_]c.JNINativeMethod{
    native("devOn", "()I", &jDevOn),
    native("devPoll", "()I", &jDevPoll),
    native("devSave", "([B)V", &jDevSave),
    native("devError", "()[B", &jDevError),
};

pub export fn JNI_OnLoad(jvm: [*c]c.JavaVM, _: ?*anyopaque) c.jint {
    var env: [*c]c.JNIEnv = null;
    if (jvm.*.*.GetEnv.?(jvm, @ptrCast(&env), c.JNI_VERSION_1_6) != c.JNI_OK) return c.JNI_ERR;
    const local = env.*.*.FindClass.?(env, "dev/boink/host/BoinkEngine");
    if (local == null) return c.JNI_ERR;
    cls = env.*.*.NewGlobalRef.?(env, local);
    env.*.*.DeleteLocalRef.?(env, local);
    if (cls == null) return c.JNI_ERR;
    m_log = env.*.*.GetStaticMethodID.?(env, cls, "log", "(I[B)V");
    m_effect = env.*.*.GetStaticMethodID.?(env, cls, "effect", "(IJ[B[B)V");
    m_wake = env.*.*.GetStaticMethodID.?(env, cls, "workWake", "()V");
    if (m_log == null or m_effect == null or m_wake == null) return c.JNI_ERR;
    if (env.*.*.RegisterNatives.?(env, cls, &methods, methods.len) != 0) return c.JNI_ERR;
    if (env.*.*.RegisterNatives.?(env, cls, &dev_methods, dev_methods.len) != 0) env.*.*.ExceptionClear.?(env);
    vm = jvm;
    return c.JNI_VERSION_1_6;
}
