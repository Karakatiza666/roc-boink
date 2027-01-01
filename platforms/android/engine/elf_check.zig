//! The symbol check of the Android `libboink_engine.a` (experiments/skip-cross-compile PLAN.md A4):
//! an `nm` of the archive's ELF objects, in Zig, so the check needs no NDK.
//! `zig build android-engine-test` embeds one archive per ABI (module `lib`), the staged
//! `boink_engine.h` (module `header`) and the expected machine (option `machine`).
//!
//! Every object is a relocatable ELF64 object of the expected machine. Each function that
//! boink_engine.h declares (`boink_engine_*`), each Roc runtime symbol and each hosted
//! function of platforms/android/Host.roc is defined with default visibility. Undefined
//! names are the Roc entry points of the app, the host callbacks of the header and names
//! of bionic (API 28) or of the NDK compiler runtime. The functions of the real task backend
//! (scheduler, fibers, stack guard) are in the archive (A6).
const std = @import("std");
const tt = std.testing;
const opts = @import("opts");

const LIB = @embedFile("lib");
const HEADER = @embedFile("header");

/// The entry points of the Roc app (platforms/android/main.roc `provides`).
const ROC_ENTRIES = [_][]const u8{ "roc_init", "roc_view", "roc_render", "roc_inspect", "roc_job", "roc_fork_join", "roc_kernel", "roc_service", "roc_keep_save", "roc_keep_load", "roc_drop_hole", "roc_drop_diff", "roc_drop_keys", "roc_drop_model", "roc_drop_str", "roc_frame", "roc_frame_spec" };
/// bionic (libc.so of API 28) and `__emutls_get_address` (thread-locals; NDK clang links its compiler runtime).
const BIONIC = [_][]const u8{
    "malloc",               "free",              "realloc",              "memcpy",                 "memmove",                "memset",
    "__stack_chk_fail",     "__errno",           "mmap64",               "mremap",                 "munmap",                 "sigaction",
    "write",                "close",             "open",                 "pread",                  "fopen",                  "fwrite",
    "fclose",               "getenv",            "sysconf",              "pthread_create",         "pthread_detach",         "pthread_mutex_lock",
    "pthread_mutex_unlock", "pthread_cond_wait", "pthread_cond_signal",  "pthread_attr_init",      "pthread_attr_destroy",   "pthread_attr_setstacksize",
    "flock",                "mkdir",             "__emutls_get_address", "lseek",                  "rename",
    // Of libm.so: the rounding of the baseline x86_64, which has no instruction for it.
    "ceil",                 "floor",             "round",                "truncf",
    // GPU14: the wait of the GPU kinds (tasks.zig).
    "pthread_cond_broadcast", "pthread_cond_timedwait", "clock_gettime",
    // Kind 4, random bytes (tasks.zig).
    "arc4random_buf",
};
/// libdl.so: work_hint.zig looks up the clock hint of Android 13. The app also runs on older versions, where a library
/// with a reference to the names themselves (`APerformanceHint_*`) does not load. So they are not allowed here.
const LIBDL = [_][]const u8{ "dlopen", "dlsym" };
/// The tables of the libraries that only some apps link. Each is a weak reference, null in every other app:
/// libboink_gpu.a for an app that calls core GpuDevice (GPU14), libboink_media.a for files, sounds, saves or texts,
/// and libboink_times.a for an app built with FRAME_TIMES=1. All apps link the same archive, so it has all three names.
const WEAK = [_][]const u8{ "boink_gpu_api", "boink_media_api", "boink_times_api" };
/// The Roc runtime and the hosted functions (platforms/android/Host.roc).
const ROC_DEFINED = [_][]const u8{
    "roc_alloc",      "roc_dealloc", "roc_realloc", "roc_dbg",       "roc_expect_failed", "roc_crashed", "roc_timer", "roc_cancel",
    "roc_fail",       "roc_log",     "roc_edit",    "roc_call",      "roc_write",         "roc_model",   "roc_env",   "roc_start",
    "roc_cancel_key", "roc_settle",  "roc_work",    "roc_work_take", "roc_dev",           "roc_grants",
};

const Set = std.StringArrayHashMapUnmanaged(void);
/// `strong`: the undefined names that are not weak.
const Syms = struct { undef: Set = .empty, strong: Set = .empty, def: Set = .empty, hidden: Set = .empty, funcs: Set = .empty, objects: usize = 0 };

fn rd(comptime T: type, b: []const u8, off: usize) T {
    return std.mem.readInt(T, b[off..][0..@sizeOf(T)], .little);
}

/// The global symbols of one ELF64 relocatable object.
fn readElf(gpa: std.mem.Allocator, o: []const u8, s: *Syms) !void {
    try tt.expect(o.len >= 64 and std.mem.eql(u8, o[0..4], "\x7fELF"));
    try tt.expectEqual(@as(u8, 2), o[4]); // ELFCLASS64
    try tt.expectEqual(@as(u8, 1), o[5]); // little-endian
    try tt.expectEqual(@as(u16, 1), rd(u16, o, 16)); // ET_REL
    try tt.expectEqual(opts.machine, rd(u16, o, 18));
    const shoff = rd(u64, o, 0x28);
    const shentsize = rd(u16, o, 0x3A);
    const shnum = rd(u16, o, 0x3C);
    for (0..shnum) |i| {
        const sh = shoff + i * shentsize;
        if (rd(u32, o, sh + 4) != 2) continue; // SHT_SYMTAB
        const off = rd(u64, o, sh + 0x18);
        const size = rd(u64, o, sh + 0x20);
        const str_sh = shoff + rd(u32, o, sh + 0x28) * shentsize;
        const str_off = rd(u64, o, str_sh + 0x18);
        var at: usize = 24; // symbol 0 is null
        while (at + 24 <= size) : (at += 24) {
            const y = off + at;
            const bind = o[y + 4] >> 4;
            const name = std.mem.sliceTo(o[str_off + rd(u32, o, y) ..], 0);
            // Every defined function, also a local one (STT_FUNC 2): the scheduler check.
            if (o[y + 4] & 0xf == 2 and rd(u16, o, y + 6) != 0 and name.len > 0) try s.funcs.put(gpa, name, {});
            if (bind != 1 and bind != 2) continue; // GLOBAL, WEAK
            if (name.len == 0) continue;
            const visible = o[y + 5] & 3 == 0; // STV_DEFAULT
            if (rd(u16, o, y + 6) == 0) {
                try s.undef.put(gpa, name, {});
                if (bind == 1) try s.strong.put(gpa, name, {});
            } else if (visible) {
                try s.def.put(gpa, name, {});
            } else try s.hidden.put(gpa, name, {});
        }
    }
    s.objects += 1;
}

/// The ELF members of a System V `ar` archive.
fn readArchive(gpa: std.mem.Allocator, a: []const u8) !Syms {
    var s: Syms = .{};
    try tt.expect(std.mem.startsWith(u8, a, "!<arch>\n"));
    var at: usize = 8;
    while (at + 60 <= a.len) {
        const size = try std.fmt.parseInt(usize, std.mem.trim(u8, a[at + 48 .. at + 58], " "), 10);
        const body = a[at + 60 .. at + 60 + size];
        if (std.mem.startsWith(u8, body, "\x7fELF")) try readElf(gpa, body, &s);
        at += 60 + size + (size & 1);
    }
    return s;
}

/// The `PREFIX*` names that the header declares: a name followed by `(` on a line that is
/// not a comment.
fn declared(gpa: std.mem.Allocator, prefix: []const u8) !Set {
    var out: Set = .empty;
    var lines = std.mem.splitScalar(u8, HEADER, '\n');
    while (lines.next()) |l| {
        const t = std.mem.trim(u8, l, " \t");
        if (std.mem.startsWith(u8, t, "*") or std.mem.startsWith(u8, t, "/*") or std.mem.startsWith(u8, t, "#")) continue;
        var from: usize = 0;
        while (std.mem.indexOfPos(u8, t, from, prefix)) |i| {
            var e = i + prefix.len;
            while (e < t.len and (std.ascii.isAlphanumeric(t[e]) or t[e] == '_')) e += 1;
            if (e < t.len and t[e] == '(') try out.put(gpa, t[i..e], {});
            from = e;
        }
    }
    return out;
}

fn contains(list: []const []const u8, name: []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, x, name)) return true;
    return false;
}

test "android libboink_engine.a: the header's entries and the Roc symbols are defined; undefined names are allowed" {
    var arena = std.heap.ArenaAllocator.init(tt.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const s = try readArchive(gpa, LIB);
    try tt.expect(s.objects > 0);

    const entries = try declared(gpa, "boink_engine_");
    const callbacks = try declared(gpa, "boink_host_");
    // A header with no entry is a parse failure, not a pass.
    try tt.expect(entries.count() >= 25);
    try tt.expect(callbacks.count() >= 5);

    var bad = false;
    for (entries.keys()) |n| if (!s.def.contains(n)) {
        std.debug.print("not defined (boink_engine.h): {s}{s}\n", .{ n, if (s.hidden.contains(n)) " (hidden)" else "" });
        bad = true;
    };
    // The frame loop is in the library (root.zig `boink_frames`).
    if (!s.undef.contains("roc_frame_spec")) {
        std.debug.print("the engine calls no roc_frame_spec: the frame loop is not in the archive\n", .{});
        bad = true;
    }
    for (ROC_DEFINED) |n| if (!s.def.contains(n)) {
        std.debug.print("not defined (Roc runtime or Host.roc): {s}\n", .{n});
        bad = true;
    };
    for (s.undef.keys()) |n| {
        if (s.def.contains(n) or s.hidden.contains(n)) continue;
        if (contains(&ROC_ENTRIES, n) or contains(&BIONIC, n) or contains(&LIBDL, n) or contains(&WEAK, n) or callbacks.contains(n)) continue;
        std.debug.print("undefined and not allowed: {s}\n", .{n});
        bad = true;
    }
    for (WEAK) |n| if (s.strong.contains(n)) {
        std.debug.print("not a weak reference, so an app without its library does not link: {s}\n", .{n});
        bad = true;
    };
    try tt.expect(!bad);
}

/// A6: the functions of the real task backend (platforms/dvui/host/{sched,fiber,guard}.zig).
/// Each one is taken by address (a fiber entry, a signal handler, the abandon hook), so the
/// optimizer keeps it. A build with a stub backend, or with no stack guard, has none of them.
const SCHEDULER = [_][]const u8{
    "sched.Sched(tasks.Glue).taskMain",
    "sched.Sched(tasks.Glue).abandonHook",
    "fiber.entry",
    "guard.onSegv",
    "guard.abandonTrampoline",
};

test "android libboink_engine.a: the real scheduler, fibers and stack guard are in the archive (A6)" {
    var arena = std.heap.ArenaAllocator.init(tt.allocator);
    defer arena.deinit();
    const s = try readArchive(arena.allocator(), LIB);
    var bad = false;
    for (SCHEDULER) |n| if (!s.funcs.contains(n)) {
        std.debug.print("not in the archive (the real task backend): {s}\n", .{n});
        bad = true;
    };
    try tt.expect(!bad);
}
