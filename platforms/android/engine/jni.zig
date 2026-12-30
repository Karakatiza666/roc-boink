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
const std = @import("std");
const builtin = @import("builtin");
const c = @import("jni_c");
const jar = @import("jar");
const anim = @import("anim");

const android = builtin.abi.isAndroid();

extern fn malloc(n: usize) ?[*]u8;
extern fn realloc(p: ?*anyopaque, n: usize) ?*anyopaque;
extern fn free(p: ?*anyopaque) void;
extern fn abort() noreturn;
extern fn write(fd: c_int, p: [*]const u8, n: usize) isize;
extern fn clock_gettime(clk: c_int, ts: *Timespec) c_int;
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
const CLIPBOARD_READ = 7;
const CLIPBOARD_WRITE = 8;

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
    native("frameState", "()I", &jFrameState),
    native("frameVsync", "(JJF)V", &jFrameVsync),
    native("frameVisible", "(I)V", &jFrameVisible),
};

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
