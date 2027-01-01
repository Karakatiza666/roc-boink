//! `libboink_engine.a`, the Zig engine adapter of the macOS platform (docs/TEMPLATE_TARGETS.md
//! 3.5, T13): `adapter.zig` over the real Roc ABI (the ZigGlue types of
//! `roc_platform_abi.zig`, made from platforms/macos/main.roc), with the C ABI
//! `boink_engine_*` of `boink_engine.h` for the Swift backend (T14).
//!
//! The library defines:
//! - the Roc runtime symbols that compiled Roc code calls (`roc_alloc`, `roc_dealloc`,
//!   `roc_realloc`, `roc_dbg`, `roc_expect_failed`, `roc_crashed`), over libSystem's
//!   `malloc` (16-byte aligned on arm64 macOS, the largest alignment Roc asks for);
//! - the hosted functions of platforms/macos/Host.roc: stage 1 (`roc_timer`,
//!   `roc_cancel`, `roc_fail`, `roc_log`, `roc_edit`) and the tasks of M9 (`roc_call`,
//!   `roc_write`, `roc_model`, `roc_env`, `roc_start`, `roc_cancel_key`: `tasks.zig`) and
//!   the await settle of M10 (`roc_settle`) and the workers of M18 (`roc_work`,
//!   `roc_work_take`: `workers.zig`);
//! - the C entries `boink_engine_*`.
//!
//! It calls (undefined in the library, checked by `nm_check.zig`): the Roc entry points
//! of the app (`roc_init`, `roc_view`, `roc_render`, `roc_drop_*`), the host callbacks
//! `boink_host_fatal`, `boink_host_log` and `boink_host_now` (Swift), and libSystem names.
//!
//! All entries are for the main thread, and so are the tasks (fibers on the main thread).
//! Worker jobs (M18) run pure Roc code on threads of their own: there the runtime symbols
//! check the job's stop flag and canary, and a crash loses only the job. So do the byte jobs of
//! `core.Worker` (hostlib/jobs, `roc_job`), whose threads have their own stack guard.
//! Mutating entries are not reentrant (a call from inside the engine is fatal). The Roc
//! runtime symbols and the hosted functions start with the fiber guard's canary
//! (`guard.enterHost`), so a task that runs out of stack is abandoned before host code
//! runs; `roc_crashed` on a fiber abandons the task (R14), on the main stack it is fatal.
const std = @import("std");
const builtin = @import("builtin");
const abi = @import("roc_platform_abi.zig");
const adapter = @import("adapter.zig");
const ops = @import("ops.zig");
const tasks = @import("tasks.zig");
const svc_desktop = @import("svc_desktop.zig");
const svc_folders = @import("svc_folders.zig");
const svc_media = @import("svc_media.zig");
const spec_host = @import("spec_host.zig");
const nav = @import("nav.zig");
const tape = if (@hasDecl(@import("root"), "boink_test_entries")) @import("tape.zig") else struct {};
const lifecycle = @import("lifecycle.zig");
const Store = @import("store");
const storage_sync = @import("storage_sync.zig");
const workers = @import("workers.zig");
const jobs = @import("jobs");
const dev = @import("dev.zig");
const controls = @import("controls.zig");
const media = @import("media.zig");
const parts = @import("parts.zig");
pub const grants = @import("grants.zig");
const guard = tasks.guard;

comptime {
    // The layouts the engine reads, from the entry point types: a change in
    // Template.roc or Host.roc fails here.
    const Op = std.meta.Child(std.meta.Child(@FieldType(@FieldType(abi.Template, "ops"), "elements_ptr")));
    if (@typeInfo(@TypeOf(abi.roc_view)).@"fn".return_type.? != abi.Template) @compileError("roc_view does not give a Template");
    if (@FieldType(abi.Template, "ops") != abi.RocList(Op)) @compileError("Template.ops is not a list of ops");
    for (.{ "a", "b" }) |f| if (@FieldType(Op, f) != abi.RocStr) @compileError("op field " ++ f);
    for (.{ "text", "keys", "act", "branch" }) |f| if (@FieldType(Op, f) != abi.RocErasedCallable) @compileError("op field " ++ f);
    if (@FieldType(Op, "code") != u8 or @FieldType(Op, "n") != u32) @compileError("op code or n");
    const CallArg = Real.CallArg;
    if (@FieldType(CallArg, "model") != abi.RocBox or @FieldType(CallArg, "env") != Real.EnvList or
        @FieldType(CallArg, "ev") != abi.RocStr or @FieldType(CallArg, "block") != u64) @compileError("Template.Call layout");
    const RA = Real.ReplyArg;
    if (@FieldType(RA, "model") != abi.RocBox or @FieldType(RA, "env") != Real.EnvList or @FieldType(RA, "time") != i64 or
        @FieldType(RA, "status") != u16 or @FieldType(RA, "value") != abi.RocStr) @compileError("reply argument layout (Host.roc)");
    if (@typeInfo(@TypeOf(abi.roc_timer)).@"fn".param_types[3].? != abi.RocErasedCallable) @compileError("Host.timer! reply");
    if (@FieldType(Real.WriteArg, "env") != Real.EnvList or @FieldType(Real.WriteArg, "model") != abi.RocBox) @compileError("Host.write! argument layout");
    if (@typeInfo(@TypeOf(abi.roc_call)).@"fn".return_type.? != tasks.Answer) @compileError("Host.call! answer");
    if (@typeInfo(@TypeOf(abi.roc_settle)).@"fn".param_types[1].? != *abi.Template) @compileError("Host.settle! table");
    if (@sizeOf(ops.Op) != 48 or @offsetOf(ops.Op, "block") != 40) @compileError("boink_op layout (boink_engine.h)");
}

// ---------------------------------------------------------------------------
// The Swift side, and libSystem
// ---------------------------------------------------------------------------

/// Never returns: the app ends (an engine failure, a Roc crash, a Zig panic, no memory).
extern fn boink_host_fatal(ptr: [*]const u8, len: usize) noreturn;
/// A line for the log: level 0 `Host.log!`, 1 `dbg`, 2 a failed `expect`.
extern fn boink_host_log(level: u32, ptr: [*]const u8, len: usize) void;

extern fn malloc(n: usize) ?*anyopaque;
extern fn free(p: ?*anyopaque) void;
extern fn realloc(p: ?*anyopaque, n: usize) ?*anyopaque;
/// Swift: keep `value` under `key` in the app's defaults dictionary (`present` 0: remove it).
extern fn boink_host_storage_write(key: [*]const u8, key_len: usize, value: [*]const u8, value_len: usize, present: u32) void;

fn fatal(msg: []const u8) noreturn {
    boink_host_fatal(msg.ptr, msg.len);
}
pub const fatalMsg = fatal;
/// A line for the host log (level 0).
pub fn log(msg: []const u8) void {
    boink_host_log(0, msg.ptr, msg.len);
}
fn panicFatal(msg: []const u8, _: ?usize) noreturn {
    var buf: [600]u8 = undefined;
    fatal(std.fmt.bufPrint(&buf, "engine panic: {s}", .{msg[0..@min(msg.len, 512)]}) catch "engine panic");
}
/// Zig panics (bounds, overflow, unreachable) go to the host.
pub const panic = std.debug.FullPanic(panicFatal);

// ---------------------------------------------------------------------------
// The Roc runtime
// ---------------------------------------------------------------------------

export fn roc_alloc(len: usize, alignment: usize) callconv(.c) *anyopaque {
    // A worker job (M18, `workers.zig`): a stop request or the canary unwinds it here.
    if (workers.onJob()) |w| {
        workers.check(w);
        if (alignment > 16) workers.outOfMemory(w);
        return malloc(len) orelse workers.outOfMemory(w);
    }
    guard.enterHost();
    defer guard.leaveHost();
    // A `core.Worker` job (hostlib/jobs): the canary ran above; a stop or no memory leaves the job.
    // Its heap (hostlib/jobs/heap.zig) when it has one, past its limit it is lost.
    if (jobs.onJob()) |t| {
        jobs.check(t);
        if (alignment > 16) jobs.lost(t, "roc_alloc: alignment > 16");
        if (jobs.heapAlloc(t, len)) |p| return p;
        return malloc(len) orelse jobs.lost(t, "out of memory");
    }
    if (alignment > 16) fatal("roc_alloc: alignment > 16");
    return malloc(len) orelse fatal("roc_alloc: out of memory");
}
export fn roc_dealloc(p: *anyopaque, _: usize) callconv(.c) void {
    guard.enterHost();
    defer guard.leaveHost();
    // A block of a job's heap: also the answer list of a job that ended, freed here.
    if (jobs.heapFree(p)) return;
    free(p);
}
export fn roc_realloc(p: *anyopaque, n: usize, _: usize) callconv(.c) *anyopaque {
    if (workers.onJob()) |w| {
        workers.check(w);
        return realloc(p, n) orelse workers.outOfMemory(w);
    }
    guard.enterHost();
    defer guard.leaveHost();
    if (jobs.onJob()) |t| jobs.check(t);
    if (jobs.heapRealloc(p, n, &malloc)) |m| return m.p;
    if (jobs.onJob()) |t| return realloc(p, n) orelse jobs.lost(t, "out of memory");
    return realloc(p, n) orelse fatal("roc_realloc: out of memory");
}
export fn roc_dbg(b: [*]const u8, l: usize) callconv(.c) void {
    if (workers.onWorkerThread()) return workers.stderr("dbg (worker): ", b[0..l]);
    if (jobs.onThread()) return jobs.stderr("dbg (job): ", b[0..l]);
    boink_host_log(1, b, l);
}
export fn roc_expect_failed(b: [*]const u8, l: usize) callconv(.c) void {
    if (workers.onWorkerThread()) return workers.stderr("expect failed (worker): ", b[0..l]);
    if (jobs.onThread()) return jobs.stderr("expect failed (job): ", b[0..l]);
    boink_host_log(2, b, l);
}
/// The message of the last `roc_crashed` on a fiber (the task layer logs it).
pub var crash_msg: [512]u8 = undefined;
pub var crash_len: usize = 0;

/// In a worker job: the job is lost. On a fiber: the task is abandoned (R14). On the main
/// stack: the app ends.
export fn roc_crashed(b: [*]const u8, l: usize) callconv(.c) void {
    // In a worker job: the job is lost, the app goes on (M18).
    if (workers.onJob()) |w| workers.crashed(w, b[0..l]);
    // In a `core.Worker` job: the job is lost with the message.
    if (jobs.onJob()) |t| jobs.crashed(t, b[0..l]);
    if (guard.onFiber()) {
        crash_len = @min(l, crash_msg.len);
        @memcpy(crash_msg[0..crash_len], b[0..crash_len]);
        guard.abandon(.crash);
    }
    var buf: [600]u8 = undefined;
    fatal(std.fmt.bufPrint(&buf, "roc crashed: {s}", .{b[0..@min(l, 512)]}) catch "roc crashed");
}

fn hAlloc(_: *abi.RocHost, n: usize, a: usize) callconv(.c) *anyopaque {
    return roc_alloc(n, a);
}
fn hDealloc(_: *abi.RocHost, p: *anyopaque, a: usize) callconv(.c) void {
    roc_dealloc(p, a);
}
fn hRealloc(_: *abi.RocHost, p: *anyopaque, n: usize, a: usize) callconv(.c) *anyopaque {
    return roc_realloc(p, n, a);
}
fn hDbg(_: *abi.RocHost, b: [*]const u8, l: usize) callconv(.c) void {
    roc_dbg(b, l);
}
fn hExpectFailed(_: *abi.RocHost, b: [*]const u8, l: usize) callconv(.c) void {
    roc_expect_failed(b, l);
}
fn hCrashed(_: *abi.RocHost, b: [*]const u8, l: usize) callconv(.c) void {
    roc_crashed(b, l);
}

var env_byte: u8 = 0;
/// The context of the glue's helpers (strings, lists, drops): the same heap as Roc's.
pub var HOST = abi.RocHost{
    .env = @ptrCast(&env_byte),
    .roc_alloc = &hAlloc,
    .roc_dealloc = &hDealloc,
    .roc_realloc = &hRealloc,
    .roc_dbg = &hDbg,
    .roc_expect_failed = &hExpectFailed,
    .roc_crashed = &hCrashed,
};

/// The job and service glue of hostlib/jobs over this platform's `abi` (`drop` and `take` free and
/// lend a job's answer list).
pub const JobGlue = jobs.RocHooks(abi, &HOST);

/// `run` of the job pool (hostlib/jobs, `core.Worker`): the app's `roc_job` on a job thread, on
/// its fiber. The message is consumed by Roc; the answer list moves to the main thread with no
/// copy (perf-010 P13).
pub fn runJob(msg: []const u8) jobs.Ran {
    const arg = abi.RocListWith(u8, false).fromSlice(msg, &HOST);
    jobs.roc(true);
    const r = abi.roc_job(arg);
    jobs.roc(false);
    return JobGlue.ran(r);
}

/// The app lists services. Nothing else refers to the hooks, so an app with none links without
/// them (hostlib/jobs `RocHooks`: `roc_service`, `roc_fork_join`, `roc_kernel`).
export fn roc_services() callconv(.c) void {
    jobs.enableServices(JobGlue.hooks(if (frames_on) &frames.serviceEvent else null));
}

/// The bytes of a Roc string ("" for an empty heap string, whose pointer may be null).
fn bytesOf(s: *const abi.RocStr) []const u8 {
    if (s.len() == 0) return "";
    return s.asSlice();
}

const EMPTY_STR = abi.RocStr.empty();

/// The engine's heap: libSystem's malloc through the C allocator interface.
pub const heap: std.mem.Allocator = .{ .ptr = undefined, .vtable = &.{
    .alloc = cAlloc,
    .resize = std.mem.Allocator.noResize,
    .remap = cRemap,
    .free = cFree,
} };
/// Every engine allocation has at most 16-byte alignment; malloc gives that.
fn cAlloc(_: *anyopaque, len: usize, a: std.mem.Alignment, _: usize) ?[*]u8 {
    if (a.toByteUnits() > 16) return null;
    return @ptrCast(malloc(len));
}
fn cRemap(_: *anyopaque, m: []u8, a: std.mem.Alignment, n: usize, _: usize) ?[*]u8 {
    if (a.toByteUnits() > 16) return null;
    return @ptrCast(realloc(m.ptr, n));
}
fn cFree(_: *anyopaque, m: []u8, _: std.mem.Alignment, _: usize) void {
    free(m.ptr);
}

const HeaderList = @FieldType(abi.__AnonStruct_b8e8ab7c4654697, "headers");

/// The real Roc ABI of the adapter.
const Real = struct {
    pub const RocStr = abi.RocStr;
    pub const Callable = abi.RocErasedCallable;
    pub const EnvList = abi.RocListWith(u64, false);
    pub const KeyList = abi.RocList(abi.RocStr);
    pub const BoolList = abi.RocListWith(bool, false);
    pub const CallArg = abi.__AnonStruct_67bc5834d04a4014;
    pub const PairArg = abi.__AnonStruct_e035cbf1eb8ca6c7;
    pub const RocTemplate = abi.Template;
    pub const Op = std.meta.Child(std.meta.Child(@FieldType(@FieldType(abi.Template, "ops"), "elements_ptr")));
    pub const Model = abi.RocBox;
    pub const no_model: abi.RocBox = null;
    pub const no_ev = abi.RocStr.empty();
    pub const roc_host = &HOST;
    pub const gpa = heap;
    pub const empty_str = &EMPTY_STR;
    /// The one argument of every reply (Host.roc).
    pub const ReplyArg = abi.__AnonStruct_b8e8ab7c4654697;

    pub fn box(m: abi.RocBox) abi.RocBox {
        return m;
    }
    pub fn increfModel(m: abi.RocBox) void {
        abi.increfBox(m, 1);
    }
    pub const slice = bytesOf;
    pub fn rocStr(b: []const u8) abi.RocStr {
        return abi.RocStr.fromSlice(b, &HOST);
    }
    pub fn dropStr(s: abi.RocStr) void {
        s.decref(&HOST);
    }
    pub fn dropKeys(ks: abi.RocList(abi.RocStr)) void {
        abi.decrefListOfStr(ks, &HOST);
    }
    pub fn dropCallable(f: abi.RocErasedCallable) void {
        abi.decrefErasedCallable(f, &HOST);
    }
    pub fn dropModel(m: abi.RocBox) void {
        if (m != null) abi.roc_drop_model(m);
    }
    pub fn dropTemplate(t: abi.Template) void {
        t.decref(&HOST);
    }
    pub fn fatal(msg: []const u8) noreturn {
        boink_host_fatal(msg.ptr, msg.len);
    }
    pub fn log(msg: []const u8) void {
        boink_host_log(0, msg.ptr, msg.len);
    }
    /// Call boxed function `f` (borrowed) with the argument at `arg` (consumed by the
    /// callee); the result goes to `ret`.
    pub fn callErased(f: abi.RocErasedCallable, ret: *anyopaque, arg: *anyopaque) void {
        const payload: *const abi.RocErasedCallablePayload = @ptrCast(@alignCast(f.?));
        var ret_desc: ?*const anyopaque = null;
        payload.callable_fn_ptr(&HOST, @ptrCast(ret), @ptrCast(arg), f.? + abi.roc_erased_callable_capture_offset, null, &ret_desc);
    }
    /// `roc_init`, then the model kept over a rebuild in its place when dev mode has one.
    pub fn init(flags: []const u8) abi.RocBox {
        const m = abi.roc_init(rocStr(flags));
        return if (dev.boink_dev_table) |t| t.kept(m) else m;
    }
    pub fn view() abi.Template {
        return abi.roc_view();
    }
    pub fn render(m: abi.RocBox) abi.RocStr {
        return abi.roc_render(m);
    }
    pub fn replyArg(m: abi.RocBox, env: EnvList, time: i64) ReplyArg {
        return .{ .model = m, .env = env, .status = 0, .headers = HeaderList.empty(), .body = abi.RocListWith(u8, false).empty(), .time = time, .value = abi.RocStr.empty() };
    }
    /// The one argument of a task write (`Host.write!`): `{ model, env }`.
    pub const WriteArg = abi.__AnonStruct_64f74e7884c6c089;
    pub fn writeArg(m: abi.RocBox, env: []const u64) WriteArg {
        return .{ .model = m, .env = if (env.len == 0) EnvList.empty() else EnvList.fromSlice(env, &HOST) };
    }
};

pub const callErased = Real.callErased;

pub const A = adapter.Adapter(Real);

// ---------------------------------------------------------------------------
// The hosted functions (platforms/macos/Host.roc). Roc gives each argument owned.
// ---------------------------------------------------------------------------

export fn roc_timer(block: u64, key: abi.RocStr, ms: u64, f: abi.RocErasedCallable) callconv(.c) void {
    A.hostTimer(block, bytesOf(&key), ms, f);
    key.decref(&HOST);
}
export fn roc_cancel(key: abi.RocStr) callconv(.c) void {
    A.hostCancel(bytesOf(&key));
    key.decref(&HOST);
}
export fn roc_fail(block: u64, f: abi.RocErasedCallable) callconv(.c) void {
    A.hostFail(block, f);
}
export fn roc_log(s: abi.RocStr) callconv(.c) void {
    const b = bytesOf(&s);
    boink_host_log(0, b.ptr, b.len);
    s.decref(&HOST);
}
export fn roc_grants(text: abi.RocStr) callconv(.c) void {
    grants.set(bytesOf(&text));
    text.decref(&HOST);
}
export fn boink_engine_element_refused(name: [*]const u8, len: usize) callconv(.c) u32 {
    return @intFromBool(grants.elementRefused(name[0..len]));
}
export fn boink_engine_redirect_allowed(url: [*]const u8, len: usize) callconv(.c) u32 {
    return @intFromBool(grants.redirectAllowed(url[0..len]));
}
export fn boink_engine_granted_origins(len: *usize) callconv(.c) [*]const u8 {
    len.* = grants.origins().len;
    return grants.origins().ptr;
}
export fn roc_edit(op: abi.RocStr, nums: abi.RocStr) callconv(.c) void {
    A.addEdit(bytesOf(&op), bytesOf(&nums));
    op.decref(&HOST);
    nums.decref(&HOST);
}

// The task hosted functions (M9, `tasks.zig`). Each one starts with the canary and the
// watchdog (`tasks.enter`), as the DVUI host's do.

export fn roc_call(kind: u32, num: u64, text: abi.RocStr, body: abi.RocListWith(u8, false)) callconv(.c) tasks.Answer {
    tasks.enter();
    defer tasks.leave();
    // A kind that waits holds nothing of Roc's: `tasks.call` copies what it keeps.
    defer body.decref(&HOST);
    defer text.decref(&HOST);
    return tasks.call(kind, num, bytesOf(&text), body.items());
}
export fn roc_write(block: u64, mode: u32, f: abi.RocErasedCallable) callconv(.c) void {
    tasks.enter();
    defer tasks.leave();
    tasks.write(block, mode, f);
}
export fn roc_model(block: u64) callconv(.c) abi.RocBox {
    tasks.enter();
    defer tasks.leave();
    return tasks.model(block);
}
export fn roc_env(block: u64) callconv(.c) abi.RocListWith(u64, false) {
    tasks.enter();
    defer tasks.leave();
    return tasks.env(block);
}
export fn roc_start(block: u64, key: abi.RocStr, f: abi.RocErasedCallable) callconv(.c) void {
    tasks.enter();
    defer tasks.leave();
    defer key.decref(&HOST);
    tasks.start(block, bytesOf(&key), f);
}
export fn roc_cancel_key(block: u64, key: abi.RocStr) callconv(.c) void {
    tasks.enter();
    defer tasks.leave();
    defer key.decref(&HOST);
    tasks.cancelKeyOf(block, bytesOf(&key));
}
/// `Host.settle!` (step M10): the end of an await's task, with the box of its settled
/// part's table (owned).
export fn roc_settle(block: u64, table: *abi.Template) callconv(.c) void {
    tasks.enter();
    defer tasks.leave();
    tasks.settle(block, table);
}

/// `Host.work!` (step M18): a job for a worker thread (owned spec and thunk); its id.
export fn roc_work(spec: abi.RocStr, thunk: abi.RocErasedCallable) callconv(.c) u64 {
    tasks.enter();
    defer tasks.leave();
    defer spec.decref(&HOST);
    return tasks.work(bytesOf(&spec), thunk);
}
/// `Host.work_take!`: the answer of a done job, handed over.
export fn roc_work_take(id: u64) callconv(.c) abi.RocErasedCallable {
    tasks.enter();
    defer tasks.leave();
    return workers.take(id);
}

// ---------------------------------------------------------------------------
// The C entries (boink_engine.h)
// ---------------------------------------------------------------------------

fn bytes(p: ?[*]const u8, n: usize) []const u8 {
    return if (n == 0) "" else (p orelse fatal("engine: null data with a length"))[0..n];
}

/// Flag bits of `boink_engine_start`.
const FLAG_CHECK: u32 = 1;

export fn boink_engine_start(flags_ptr: ?[*]const u8, flags_len: usize, flags: u32) callconv(.c) void {
    tasks.init();
    A.start(tasks.tapeFlags() orelse bytes(flags_ptr, flags_len), flags & FLAG_CHECK != 0);
    if (frames_on) frames.start();
}
export fn boink_engine_dispatch(block: u64, handler: u32, data: ?[*]const u8, len: usize) callconv(.c) u32 {
    return @intFromBool(A.dispatch(block, handler, bytes(data, len)));
}
export fn boink_engine_fire(block: u64, sub: u32, data: ?[*]const u8, len: usize) callconv(.c) u32 {
    return @intFromBool(A.fire(block, sub, bytes(data, len)));
}
/// The router's host (RT6, `nav.zig`): the host's own Back and Forward (`n` entries along the
/// history; 1 when it moved, and the app gets a `pop`), a push of its own, the current entry
/// (index, count, URL), and what the app asked of the host since the last call.
export fn boink_engine_nav_go(n: i32) callconv(.c) u32 {
    return @intFromBool(A.navGo(n));
}
export fn boink_engine_nav_push(url: ?[*]const u8, len: usize) callconv(.c) void {
    A.navPush(bytes(url, len));
}
export fn boink_engine_nav_replace(url: ?[*]const u8, len: usize) callconv(.c) void {
    A.navReplace(bytes(url, len));
}
export fn boink_engine_nav_link(url: ?[*]const u8, len: usize) callconv(.c) void {
    A.navLink(bytes(url, len));
}
export fn boink_engine_nav_tab(k: u32) callconv(.c) u32 {
    return @intFromBool(A.navTab(k));
}
export fn boink_engine_nav_state(at: *u32, count: *u32) callconv(.c) void {
    const s = nav.state();
    at.* = s[0];
    count.* = s[1];
}
export fn boink_engine_nav_back() callconv(.c) u32 {
    return nav.back();
}
export fn boink_engine_nav_url(len: *usize) callconv(.c) [*]const u8 {
    const u = nav.current();
    len.* = u.len;
    return u.ptr;
}
/// The close guard, the quit and keep running (mac-shell 3.9 and 3.10, `lifecycle.zig`): pure decisions on the flags
/// of the windows (`BOINK_WIN_*`) and the count of mounted leave guards.
export fn boink_engine_leave_guards() callconv(.c) u32 {
    return nav.guards();
}
export fn boink_engine_close_action(window: u32, guards: u32) callconv(.c) u32 {
    return @backingInt(lifecycle.closeAction(window, guards));
}
export fn boink_engine_quit_step(windows: ?[*]const u32, n: usize, guards: u32, index: *u32) callconv(.c) u32 {
    const list: []const u32 = if (n == 0) &.{} else windows.?[0..n];
    var at: usize = 0;
    const step = lifecycle.quitStep(list, guards, &at);
    index.* = @intCast(at);
    return @backingInt(step);
}
export fn boink_engine_keep_running(windows: ?[*]const u32, n: usize, status_items: u32, dock_icon: u32) callconv(.c) u32 {
    const list: []const u32 = if (n == 0) &.{} else windows.?[0..n];
    return @intFromBool(lifecycle.keepRunning(list, status_items, dock_icon != 0));
}
export fn boink_engine_ask(from: *u32, to: *u32, text: *[*]const u8, len: *usize) callconv(.c) u32 {
    const a = nav.ask();
    from.* = a.from;
    to.* = a.to;
    text.* = a.text.ptr;
    len.* = a.text.len;
    return a.kind;
}
export fn boink_engine_timer(id: u32, time_ms: i64) callconv(.c) u32 {
    return @intFromBool(A.timer(id, time_ms));
}
export fn boink_engine_left(block: u64) callconv(.c) u32 {
    return @intFromBool(A.left(block));
}
export fn boink_engine_lazy_range(block: u64, slot: u32, start: u32, end: u32, view: u32) callconv(.c) void {
    A.lazyRange(block, slot, start, end, view);
}
export fn boink_engine_lazy_pin(block: u64, slot: u32, row: u64) callconv(.c) void {
    A.lazyPin(block, slot, row);
}
export fn boink_engine_lazy_find(block: u64, slot: u32, key: [*]const u8, len: usize) callconv(.c) u32 {
    return A.lazyFind(block, slot, key[0..len]);
}
export fn boink_engine_live(block: u64) callconv(.c) u32 {
    return @intFromBool(A.live(block));
}
export fn boink_engine_live_blocks() callconv(.c) u32 {
    return A.E.LIVE;
}
export fn boink_engine_ops(len: *usize) callconv(.c) [*]const ops.Op {
    len.* = A.BUF.ops.items.len;
    return A.BUF.ops.items.ptr;
}
export fn boink_engine_arena(len: *usize) callconv(.c) [*]const u8 {
    len.* = A.BUF.arena.items.len;
    return A.BUF.arena.items.ptr;
}
export fn boink_engine_ops_clear() callconv(.c) void {
    A.opsClear();
}

var RENDER_OUT: std.ArrayList(u8) = .empty;

/// The static render of the model (`View.render_in` in law mode, each settled await part
/// as the render of its table's op 0), valid until the next call.
export fn boink_engine_render(len: *usize) callconv(.c) [*]const u8 {
    A.render(&RENDER_OUT);
    len.* = RENDER_OUT.items.len;
    return RENDER_OUT.items.ptr;
}

/// The broken promises of the convention check since the last call, valid until the
/// next mutating entry.
export fn boink_engine_check_report(len: *usize) callconv(.c) [*]const u8 {
    const r = A.report();
    len.* = r.len;
    return r.ptr;
}

/// An HTTP answer (M12, `Http.swift`; main thread): request `id` of `boink_host_http_start`
/// got status `status` (0 a network error, with the message as `head`; 1 a timeout), the
/// response headers as `name\tvalue\n` lines in `head`, and the body. An answer for a request
/// that is not waited for any more is dropped.
export fn boink_engine_http_done(id: u32, status: u16, head_ptr: ?[*]const u8, head_len: usize, body_ptr: ?[*]const u8, body_len: usize) callconv(.c) void {
    tasks.httpAnswer(id, status, bytes(head_ptr, head_len), bytes(body_ptr, body_len));
}

/// The host has a client for `pf.WebSocket` (sockets.zig). `ask` gets the BOINK_SOCKET_*. Before the start.
export fn boink_engine_sockets(ask: *const fn (id: u32, what: u32, num: u64, bytes: ?[*]const u8, len: usize) callconv(.c) void) callconv(.c) void {
    tasks.openSockets(ask);
}

/// What happened to a connection of `pf.WebSocket` (sockets.zig; main thread, outside the engine).
export fn boink_engine_socket(id: u32, what: u32, num: u64, ptr: ?[*]const u8, len: usize) callconv(.c) void {
    tasks.socketEvent(id, what, num, bytes(ptr, len));
}

/// The worker jobs and services with `on_quit: Finish` that a quit waits for (main thread).
export fn boink_engine_quit_work() callconv(.c) u32 {
    return workers.quitWork() + jobs.quitWork();
}

/// Worker answers are waiting (M18: after `boink_host_work_wake`, on the main thread):
/// deliver them; the tasks run before it returns.
export fn boink_engine_work_done() callconv(.c) void {
    tasks.workDone();
}

/// The GPU kinds 120 to 138 (tasks.zig). macOS loads `libboink_gpu.dylib` from the app at the first
/// one. The iOS host gives the table of `libboink_gpu.a` (`boink_engine_host`).
pub const boink_gpu = builtin.os.tag.isDarwin();
pub const boink_gpu_load = builtin.os.tag == .macos;
/// The SQLite kinds (svc_sqlite.zig): the system library, on macOS only.
pub const boink_sqlite = builtin.os.tag == .macos;

/// A GPU surface element (GPU14; `gpu-surface`, main thread, outside the engine): `what`
/// 0 laid out with `native` (an ANativeWindow; null: none) at `w` x `h` device pixels, 1 a new
/// size, 2 it goes (returns when the GPU thread has let go of `native`).
export fn boink_engine_gpu_surface(name_ptr: ?[*]const u8, name_len: usize, native: ?*anyopaque, w: u32, h: u32, what: u32) callconv(.c) void {
    tasks.gpuSurface(bytes(name_ptr, name_len), native, w, h, what);
    if (frames_on) frames.surface(bytes(name_ptr, name_len), w, h, what);
}

/// The frame loop of `main.game` (F6, `frame_loop.zig`): macOS and iOS, and Android by its root.
pub const boink_frames = builtin.os.tag.isDarwin();
const frames = if (@hasDecl(@import("root"), "boink_frames") and @import("root").boink_frames) @import("frame_loop.zig") else struct {};
const frames_on = @hasDecl(frames, "state");

/// Bit 0: the app has a `game`; bit 1: the host's display link runs; bit 2: the game draws on a surface.
export fn boink_engine_frame_state() callconv(.c) u32 {
    return if (frames_on) frames.state() else 0;
}

/// A display refresh (main thread, outside the engine): one turn of the loop when it runs.
/// `now_ns` on the clock of `boink_host_frame_now`, `present_ns` the refresh the step draws
/// for, `scale` the pixels of a point. The tasks run before it returns.
export fn boink_engine_frame_vsync(now_ns: u64, present_ns: u64, scale: f32) callconv(.c) void {
    if (frames_on) frames.vsync(now_ns, present_ns, scale);
}

/// The window is on screen (1) or occluded or minimized (0): the loop stops.
export fn boink_engine_frame_visible(visible: u32) callconv(.c) void {
    if (frames_on) frames.setVisible(visible != 0);
}

/// The parts of the host for devices, files, sounds, saves and text (parts.zig), before the start.
export fn boink_engine_host(p: *const parts.Parts) callconv(.c) void {
    parts.set(heap, p.*) catch fatalMsg("boink_engine_host: out of memory");
}

/// An event of an input device (controls.zig). No Roc runs, so it may come inside an entry.
export fn boink_engine_input(what: u32, id: u64, x: f32, y: f32, z: f32, w: f32, time_ns: u64) callconv(.c) void {
    if (frames_on) frames.input(.{ .what = what, .id = id, .x = x, .y = y, .z = z, .w = w, .time_ns = time_ns });
}

/// The place of a `gpu-surface` in the window: 1 when it is the surface of the frame loop.
export fn boink_engine_surface_place(name: ?[*]const u8, name_len: usize, x: f32, y: f32, w: f32, h: f32) callconv(.c) u32 {
    return if (frames_on) @intFromBool(frames.setPlace(bytes(name, name_len), .{ .x = x, .y = y, .w = w, .h = h })) else 0;
}

/// The connected gamepads, before each `boink_engine_frame_vsync`.
export fn boink_engine_pads(list: ?[*]const controls.Pad, count: u32) callconv(.c) void {
    if (frames_on) frames.setPads(if (list) |p| p[0..count] else &.{});
}

/// The labels of the keys on the layout of the user.
export fn boink_engine_key_labels(text: ?[*]const u8, len: usize) callconv(.c) void {
    tasks.setKeyLabels(controls.labelLines(heap, bytes(text, len), controls.own_system) catch fatalMsg("boink_engine_key_labels: out of memory"));
    if (frames_on) frames.labelsChanged();
}

/// The life of the app for its sounds and saves.
export fn boink_engine_app(what: u32, ms: u32) callconv(.c) u32 {
    return media.app(what, ms);
}

/// Storage and picked files (M11, M13; hostlib/store.zig): the maps outlive
/// `boink_engine_deinit`, so a spec's `reload` keeps the store; a change of the local area goes
/// to Swift (`boink_host_storage_write`, UserDefaults).
pub var store: Store = .init(.{ .gpa = heap, .writeBack = storageWriteBack, .fatal = storeFatal });

fn storageWriteBack(key: []const u8, value: ?[]const u8) void {
    if (value) |v|
        boink_host_storage_write(key.ptr, key.len, v.ptr, v.len, 1)
    else
        boink_host_storage_write(key.ptr, key.len, key.ptr, 0, 0);
}
fn storeFatal(msg: []const u8) noreturn {
    guard.fatal(msg);
}

/// Storage (M11): an entry of the app's local store (`area` 0) or session store
/// (1), with no write back: Swift loads the defaults dictionary with it before the start.
export fn boink_engine_storage_put(area: u32, key_ptr: ?[*]const u8, key_len: usize, value_ptr: ?[*]const u8, value_len: usize) callconv(.c) void {
    store.put(area, bytes(key_ptr, key_len), bytes(value_ptr, value_len));
}

/// The keys the last `boink_engine_storage_adopt` changed (owned; replaced by the next).
var adopted: std.ArrayList([]u8) = .empty;

/// ST9: the app's local store as the defaults suite holds it now (another process may have
/// written it): the whole `boinkStorage` dictionary as `storage_sync.zig` packs it. The local
/// area becomes it with no write back. The number of keys whose value differs (added, changed,
/// removed) is returned; `boink_engine_storage_changed` names them. A process's own writes
/// leave the suite equal to the store: 0, and nothing fires. A buffer that does not unpack
/// changes nothing (0).
export fn boink_engine_storage_adopt(blob_ptr: ?[*]const u8, blob_len: usize) callconv(.c) u32 {
    for (adopted.items) |k| heap.free(k);
    adopted.clearRetainingCapacity();
    var keys: std.ArrayList([]const u8) = .empty;
    defer keys.deinit(heap);
    var values: std.ArrayList([]const u8) = .empty;
    defer values.deinit(heap);
    storage_sync.unpack(heap, bytes(blob_ptr, blob_len), &keys, &values) catch return 0;
    store.adopt(keys.items, values.items, &adopted);
    return @intCast(adopted.items.len);
}

/// The `index`th key of the last `boink_engine_storage_adopt`, in byte order; null past the end.
export fn boink_engine_storage_changed(index: u32, len: *usize) callconv(.c) ?[*]const u8 {
    if (index >= adopted.items.len) return null;
    len.* = adopted.items[index].len;
    return adopted.items[index].ptr;
}

/// A picked file (M13; a file button's open panel or a drop): its path, name, media type
/// and size. The handle for the `files` event, or 0 when the engine keeps 64 already.
export fn boink_engine_file_add(path_ptr: ?[*]const u8, path_len: usize, name_ptr: ?[*]const u8, name_len: usize, mime_ptr: ?[*]const u8, mime_len: usize, size: u64) callconv(.c) u32 {
    const path = bytes(path_ptr, path_len);
    const name = bytes(name_ptr, name_len);
    const mime = bytes(mime_ptr, mime_len);
    if (std.mem.eql(u8, mime, Store.FOLDER_MIME)) return svc_folders.addPickedFolder(path, name);
    return store.addPath(path, name, mime, size);
}

/// The path of the picked file or folder `id`, for a drag out; null when the handle is gone or
/// has no path (a test run's file). Valid until the handle goes.
export fn boink_engine_file_path(id: u32, len: *usize) callconv(.c) ?[*]const u8 {
    const file = store.find(id) orelse return null;
    if (file.path.len == 0) return null;
    len.* = file.path.len;
    return file.path.ptr;
}

/// The end of save `id` of `boink_host_save` (main thread): 200 and where it went, 7
/// dismissed, 6 failed (`where` why). The tasks run before it returns.
export fn boink_engine_save_done(id: u32, status: u16, where_ptr: ?[*]const u8, where_len: usize) callconv(.c) void {
    tasks.saveDone(id, status, bytes(where_ptr, where_len));
}

/// The later answer of clipboard call `id` of `boink_host_clipboard` (main thread): 200 (a
/// read: `text` the clipboard's text), 7 empty, 5 denied, 3 not here (`text` why). The tasks
/// run before it returns.
export fn boink_engine_clipboard_done(id: u32, status: u16, text_ptr: ?[*]const u8, text_len: usize) callconv(.c) void {
    tasks.clipboardDone(id, status, bytes(text_ptr, text_len));
}

/// The later answer of desktop call `id` of `boink_host_desktop` (main thread): the status of
/// the notification request (200, 5 denied, 6 failed, 7 not asked), `text` why it failed.
export fn boink_engine_desktop_done(id: u32, status: u16, text_ptr: ?[*]const u8, text_len: usize) callconv(.c) void {
    svc_desktop.hostDone(id, status, bytes(text_ptr, text_len));
}

/// The later answer of folder call `id` of `boink_host_folder` (main thread): 200 (`text` the
/// folder's path), 7 the user dismissed the panel, 6 failed (`text` why).
export fn boink_engine_folder_done(id: u32, status: u16, text_ptr: ?[*]const u8, text_len: usize) callconv(.c) void {
    svc_folders.hostDone(id, status, bytes(text_ptr, text_len));
}

/// The later answer of media call `id` of `boink_host_media` (main thread): the status, `num`
/// (a capture or recording id), and `data` (the text, or the bytes of a waveform or the device
/// lines).
export fn boink_engine_media_done(id: u32, status: u16, num: u64, data_ptr: ?[*]const u8, data_len: usize) callconv(.c) void {
    svc_media.hostDone(id, status, num, bytes(data_ptr, data_len));
}

/// `Host.dev!`: the app is a dev build (`boink dev`); dev mode turns on when
/// `BOINK_DEV_STATE` is set (`dev.zig`).
export fn roc_dev() callconv(.c) void {
    dev.on();
}

/// Dev mode (`dev.zig`): 1 when it is on (after `boink_engine_start`).
export fn boink_engine_dev_on() callconv(.c) u32 {
    return @intFromBool(dev.boink_dev_table != null);
}
/// 0 nothing; 1 new markup swapped in (apply the batch); 2 SIGTERM or the quit file: save, then quit.
export fn boink_engine_dev_poll() callconv(.c) u32 {
    const t = dev.boink_dev_table orelse return 0;
    return t.poll();
}
/// Save the state for the next build: the model, and the window's place `X Y W H`.
export fn boink_engine_dev_save(where_ptr: ?[*]const u8, where_len: usize) callconv(.c) void {
    const t = dev.boink_dev_table orelse return;
    t.save(bytes(where_ptr, where_len));
}
/// The window's place `X Y W H` saved by the last build ("" none).
export fn boink_engine_dev_place(len: *usize) callconv(.c) [*]const u8 {
    const p = if (dev.boink_dev_table) |t| t.place() else "";
    len.* = p.len;
    return p.ptr;
}

/// The build error boink wrote (`dev-error`), as the last poll read it ("" none).
export fn boink_engine_dev_error(len: *usize) callconv(.c) [*]const u8 {
    const e = if (dev.boink_dev_table) |t| t.err() else "";
    len.* = e.len;
    return e.ptr;
}

export fn boink_engine_deinit() callconv(.c) void {
    if (frames_on) frames.stop();
    tasks.deinit();
    A.deinit();
    grants.reset();
    RENDER_OUT.deinit(heap);
    RENDER_OUT = .empty;
}

// ---------------------------------------------------------------------------
// Test entries: only when the root module declares `boink_test_entries` (the Linux test
// host, `linux_host.zig`, and the test variant of the Swift library, `test_root.zig`).
// The release library has none, so they cost it 0 B.
// ---------------------------------------------------------------------------

/// The hole calls of the engine's last mount or refresh.
fn testCalls() callconv(.c) u32 {
    return A.E.STAT_CALLS;
}

/// ns of the convention check in the last entry: the benchmark's engine time leaves it out.
fn testCheckNs() callconv(.c) u64 {
    return A.CHECK_NS;
}

/// The task trace since the last call (`tasks.zig`), valid until the next entry.
fn testTrace(len: *usize) callconv(.c) [*]const u8 {
    const t = tasks.takeTrace();
    len.* = t.len;
    return t.ptr;
}

/// Live tasks.
fn testTasks() callconv(.c) u32 {
    return tasks.liveCount();
}

/// Simulated HTTP (the spec steps of `Step.macos_runs`; `tasks.zig`): on, every request waits
/// in the simulation instead of going to `boink_host_http_start`.
fn testHttpSim(on: u32) callconv(.c) void {
    tasks.simSet(on != 0);
}
/// `stub-http`: label, url, status, headers (`name\tvalue\n` lines), body.
fn testStubHttp(l: ?[*]const u8, ln: usize, u: ?[*]const u8, un: usize, status: u32, h: ?[*]const u8, hn: usize, b: ?[*]const u8, bn: usize) callconv(.c) void {
    tasks.simStub(bytes(l, ln), bytes(u, un), @intCast(status), bytes(h, hn), bytes(b, bn));
}
/// `stub-http-reject`: label, kind (1 network, 2 timeout), detail.
fn testStubReject(l: ?[*]const u8, ln: usize, kind: u32, d: ?[*]const u8, dn: usize) callconv(.c) void {
    tasks.simReject(bytes(l, ln), @intCast(kind), bytes(d, dn));
}
/// `run-effect N`: "" when it ran, else the reason.
fn testRunEffect(n: u64, len: *usize) callconv(.c) [*]const u8 {
    const r = tasks.simRun(n);
    len.* = r.len;
    return r.ptr;
}
/// `expect-pending-effects`: the requests waiting for `run-effect`.
fn testPendingEffects() callconv(.c) u32 {
    return tasks.simPending();
}

/// `worker-pool N` (M18): at most N worker threads, and N job threads (before the first job).
fn testWorkerPool(n: u32) callconv(.c) void {
    workers.setLimit(n);
    jobs.setLimit(n);
}
/// `await-jobs N`: 1 when `n` jobs run on threads, 0 when they do not within `ms` of real time.
fn testJobsRun(n: u32, ms: u32) callconv(.c) u32 {
    for (0..ms) |_| {
        if (jobs.counts().running == n) return 1;
        _ = std.c.nanosleep(&.{ .sec = 0, .nsec = std.time.ns_per_ms }, null);
    }
    return 0;
}
/// `host expect fork-copies N`, `host expect job-copies N`: the fork chunks and results (0) or
/// the job answers (1) that the glue copied because they were not unique (perf-010 P13, F8).
/// `host expect job-heaps N`, `host expect job-heap-bytes N`: the heaps of jobs and services
/// that live (2) and the bytes of slabs they hold (3), hostlib/jobs/heap.zig (SV28).
fn testCopies(which: u32) callconv(.c) u64 {
    return switch (which) {
        0 => jobs.fork_copies.load(.monotonic),
        1 => jobs.job_copies.load(.monotonic),
        2 => jobs.heap.heaps.load(.monotonic),
        else => jobs.heap.held_bytes.load(.monotonic),
    };
}
/// `expect-workers`: limit, live, running, queued, started, answered, lost, stopped,
/// timed out, dropped.
fn testWorkers(out: [*]u64) callconv(.c) void {
    const k = workers.countsNow();
    const v = [10]u64{ k.limit, k.live, k.running, k.queued, k.started, k.answered, k.lost, k.stopped, k.timed_out, k.dropped };
    @memcpy(out[0..10], &v);
}
/// `await-work`: 1 a reply is waiting (then call `boink_engine_work_done`), 0 no job in
/// flight, 2 none came within `ms` of real time.
fn testWorkWait(ms: u64) callconv(.c) u32 {
    // GPU answers (GPU14), then `core.Worker` jobs (hostlib/jobs), the closures of `pf.Worker`,
    // then the IO pool.
    const g = tasks.gpuWaitReply(ms);
    if (g != 0) return g;
    const j = jobs.waitReply(ms);
    if (j == 1) return 1;
    const w = workers.waitReply(ms);
    if (w == 1) return 1;
    const p = tasks.ioWaitReply(ms);
    return if (p != 0) p else if (w != 0) w else j;
}

/// `await-frame`: 1 the GPU thread woke the host (then call `boink_engine_work_done`), 2 it
/// did not within `ms` of real time.
fn testFrameWait(ms: u64) callconv(.c) u32 {
    return tasks.gpuWaitWake(ms);
}

/// The arrival turns run so far: a wake may be of an earlier answer, so `await-frame`
/// waits until this grows.
fn testFrameArrivals() callconv(.c) u64 {
    return if (frames_on) frames.arrival_turns else 0;
}

fn testPicture(n: [*]const u8, nn: usize, path: [*:0]const u8, colours: *u32) callconv(.c) u64 {
    return tasks.gpuPicture(n[0..nn], path, colours);
}

/// A tape for the app that starts next: 0 when it is not a whole one of this contract.
fn testTape(t: ?[*]const u8, n: usize) callconv(.c) u32 {
    return @intFromBool(tape.load(bytes(t, n)));
}
/// A step of the replay: the next turn when it is time for it, then the answers of the tape and the
/// tasks. How many records of the tape are done.
fn testTapeStep() callconv(.c) u64 {
    var none: u8 = 0;
    A.external("boink_engine_test_tape_step", &tapeStep, &none);
    return if (tape.player()) |p| p.next else 0;
}
fn tapeStep(_: *anyopaque) void {
    if (frames_on) frames.tapeTurn();
}
/// Why the replay is not the recording with `turns` turns: "" when it is.
fn testTapeWhy(turns: u64, len: *usize) callconv(.c) [*]const u8 {
    const why = if (tape.player()) |p| p.why(@intCast(turns)) orelse "" else "no tape";
    len.* = why.len;
    return why.ptr;
}

/// The source `audio.level` of a test run (`svc_media.testLevel`).
fn testAudioLevel() callconv(.c) f32 {
    return svc_media.testLevel();
}

/// Storage and picked files in a test run (M11, M13): saves are recorded, no panel.
fn testFilesSim(on: u32) callconv(.c) void {
    tasks.filesSim(on != 0);
}
/// `files`, `drop`: a file of the spec's setup gets a handle (0: refused, 64 live).
fn testFileAdd(n: ?[*]const u8, nn: usize, m: ?[*]const u8, mn: usize, b: ?[*]const u8, bn: usize) callconv(.c) u32 {
    const name = bytes(n, nn);
    const content = bytes(b, bn);
    // A folder of the setup, picked by a folder `file-button`.
    if (std.mem.eql(u8, bytes(m, mn), Store.FOLDER_MIME)) return svc_folders.addSetupFolder(name);
    // `host-answer "file-on-disk"`: a real file, whose reads go through the IO pool.
    if (spec_host.take("file-on-disk") != null) {
        var buf: [1024]u8 = undefined;
        const path = tasks.diskFile(&buf, name, content) orelse return 0;
        return store.addPath(path, name, bytes(m, mn), content.len);
    }
    return store.addBytes(name, bytes(m, mn), content);
}
/// `host-event "drag-out"`: the name of the handle `id`, or null.
fn testFileName(id: u32, len: *usize) callconv(.c) ?[*]const u8 {
    const file = store.find(id) orelse return null;
    len.* = file.name.len;
    return file.name.ptr;
}
/// `expect-storage`: the value of `key` in the local store; null when there is none.
fn testStorageGet(k: ?[*]const u8, kn: usize, len: *usize) callconv(.c) ?[*]const u8 {
    const v = store.get(0, bytes(k, kn)) orelse return null;
    len.* = v.len;
    return v.ptr;
}
/// `expect-saved`: the last save to `name`; null when there is none.
fn testSaved(n: ?[*]const u8, nn: usize, len: *usize) callconv(.c) ?[*]const u8 {
    const v = store.savedAs(bytes(n, nn)) orelse return null;
    len.* = v.len;
    return v.ptr;
}

/// `host-answer`: the next request for `name` gets this answer (`spec_host.zig`).
fn testHostAnswer(n: ?[*]const u8, nn: usize, status: u16, t: ?[*]const u8, tn: usize, hold: u32) callconv(.c) void {
    spec_host.stage(bytes(n, nn), .{ .status = status, .text = bytes(t, tn), .hold = hold != 0 });
}
/// A request of a service of the Swift host, for `expect-host`.
fn testHostRecord(l: ?[*]const u8, ln: usize) callconv(.c) void {
    spec_host.record(bytes(l, ln));
}
/// `expect-host "LINE"`: 1 a record equals LINE (and is taken off), else 0.
fn testHostExpect(l: ?[*]const u8, ln: usize) callconv(.c) u32 {
    return @intFromBool(spec_host.expect(bytes(l, ln)));
}
/// `expect-host`: the oldest record that no `expect-host` took, or null.
fn testHostUnexpected(len: *usize) callconv(.c) ?[*]const u8 {
    const r = spec_host.unexpected() orelse return null;
    len.* = r.len;
    return r.ptr;
}
/// `folder`: one file of a setup folder; `path` empty for a folder with no file.
fn testFolderFile(f: ?[*]const u8, fn_: usize, p: ?[*]const u8, pn: usize, t: ?[*]const u8, tn: usize) callconv(.c) void {
    spec_host.addFolderFile(bytes(f, fn_), bytes(p, pn), bytes(t, tn));
}

comptime {
    if (@hasDecl(@import("root"), "boink_test_entries")) {
        @export(&testHostAnswer, .{ .name = "boink_engine_test_host_answer" });
        @export(&testHostRecord, .{ .name = "boink_engine_test_host_record" });
        @export(&testHostExpect, .{ .name = "boink_engine_test_host_expect" });
        @export(&testHostUnexpected, .{ .name = "boink_engine_test_host_unexpected" });
        @export(&testFolderFile, .{ .name = "boink_engine_test_folder_file" });
        @export(&testFilesSim, .{ .name = "boink_engine_test_files_sim" });
        @export(&testAudioLevel, .{ .name = "boink_engine_test_audio_level" });
        @export(&testFileAdd, .{ .name = "boink_engine_test_file_add" });
        @export(&testFileName, .{ .name = "boink_engine_test_file_name" });
        @export(&testStorageGet, .{ .name = "boink_engine_test_storage_get" });
        @export(&testSaved, .{ .name = "boink_engine_test_saved" });
        @export(&testWorkerPool, .{ .name = "boink_engine_test_worker_pool" });
        @export(&testJobsRun, .{ .name = "boink_engine_test_jobs_run" });
        @export(&testCopies, .{ .name = "boink_engine_test_copies" });
        @export(&testWorkers, .{ .name = "boink_engine_test_workers" });
        @export(&testWorkWait, .{ .name = "boink_engine_test_work_wait" });
        @export(&testFrameWait, .{ .name = "boink_engine_test_frame_wait" });
        @export(&testFrameArrivals, .{ .name = "boink_engine_test_frame_arrivals" });
        @export(&testTape, .{ .name = "boink_engine_test_tape" });
        @export(&testTapeStep, .{ .name = "boink_engine_test_tape_step" });
        @export(&testTapeWhy, .{ .name = "boink_engine_test_tape_why" });
        @export(&testPicture, .{ .name = "boink_engine_test_picture" });
        @export(&testHttpSim, .{ .name = "boink_engine_test_http_sim" });
        @export(&testStubHttp, .{ .name = "boink_engine_test_stub_http" });
        @export(&testStubReject, .{ .name = "boink_engine_test_stub_reject" });
        @export(&testRunEffect, .{ .name = "boink_engine_test_run_effect" });
        @export(&testPendingEffects, .{ .name = "boink_engine_test_pending_effects" });
        @export(&testCalls, .{ .name = "boink_engine_test_calls" });
        @export(&testCheckNs, .{ .name = "boink_engine_test_check_ns" });
        @export(&testTrace, .{ .name = "boink_engine_test_trace" });
        @export(&testTasks, .{ .name = "boink_engine_test_tasks" });
    }
}
