//! The symbol check of `libboink_engine.a` for aarch64-macos (docs/TEMPLATE_TARGETS.md
//! T13) and for both iOS slices (docs/MOBILE_DEV_DESIGN.md 3.1): an `nm -u` of the archive's Mach-O objects, in Zig, because the GNU nm of a
//! Linux machine reads no Mach-O. `zig build macos-engine-test` embeds the library that
//! `zig build macos-engine` makes (module `lib`), and `zig build ios-engine` each iOS one. The
//! option `platform` is the `LC_BUILD_VERSION` platform that each tagged object must have.
//!
//! Undefined external symbols (not defined by another member) must be in one of three
//! groups: the Roc entry points of the app (platforms/macos/main.roc `provides`), the
//! host callbacks (`boink_host_*`, boink_engine.h), and libSystem names. Each C entry of
//! boink_engine.h, each Roc runtime symbol and each hosted function of
//! platforms/macos/Host.roc must be defined.
const std = @import("std");
const tt = std.testing;

const LIB = @embedFile("lib");
const opts = @import("opts");

/// The entry points of the Roc app the library calls. `roc_service`, `roc_fork_join` and `roc_kernel`
/// are referenced only by the hooks that `roc_services` gives to hostlib/jobs. An app without services
/// does not call `roc_services`, so its link drops these references.
const ROC_ENTRIES = [_][]const u8{ "roc_frame", "roc_frame_spec", "roc_init", "roc_view", "roc_render", "roc_inspect", "roc_job", "roc_service", "roc_fork_join", "roc_kernel", "roc_keep_save", "roc_keep_load", "roc_drop_hole", "roc_drop_diff", "roc_drop_keys", "roc_drop_model", "roc_drop_str" };
/// The host callbacks (Swift, T14).
const HOST_CALLBACKS = [_][]const u8{ "boink_host_fatal", "boink_host_log", "boink_host_now", "boink_host_http_start", "boink_host_http_cancel", "boink_host_work_wake", "boink_host_storage_write", "boink_host_save", "boink_host_pointer", "boink_host_frame_now", "boink_host_clipboard", "boink_host_desktop", "boink_host_folder", "boink_host_region", "boink_host_media" };
/// libSystem: the heap of the Roc runtime and the engine (libsystem_malloc), the memory
/// functions Zig emits (libsystem_platform), the stack protector (libsystem_c); for the
/// task scheduler (M9): the fiber stacks (`mmap`, `mprotect`, `madvise`, `munmap`,
/// `__error`), the stack guard's signals and its fatal path (`sigaction`, `sigaltstack`,
/// `write`, `_exit`), its clock (`clock_gettime`) and its thread-local state
/// (`_tlv_bootstrap`, libdyld); for the workers (M18): their threads and their stack size,
/// lock and pool size (`pthread_*`, `sysconf`, `getenv`), and for the jobs of `core.Worker` the stop signal (`pthread_kill`, `pthread_self`); for picked files (M13): reads of
/// a picked path (`open`, `pread`, `close`), the lock files of `io.exclusive!` (ST10: `open`, `flock`, `mkdir`, `close`) and a test run's `BOINK_SAVE_DIR` (`fopen`,
/// `fwrite`, `fclose`); `memset_pattern16`, which LLVM may emit for a fill of a repeated
/// 16-byte value on Darwin (libsystem_platform, in libSystem.tbd); for the GPU kinds (GPU15):
/// the loader of `libboink_gpu.dylib` and `libboink_media.dylib` (`dlopen`, `dlsym`) and the answer wait; for random
/// bytes (kind 4): `arc4random_buf`; for folders (kinds 190 to 198): `realpath`.
const LIBSYSTEM = [_][]const u8{
    "malloc",                  "free",                  "realloc",                              "memcpy",                            "memmove",                          "memset",                                "bzero",                                  "__stack_chk_fail",                 "__stack_chk_guard",
    "mmap",                    "mprotect",              "madvise",                              "munmap",                            "__error",                          "sigaction",                             "sigaltstack",                            "write",                            "_exit",
    "clock_gettime",           "_tlv_bootstrap",        "pthread_create",                       "pthread_detach",                    "pthread_mutex_lock",               "pthread_mutex_unlock",                  "pthread_cond_wait",                      "pthread_cond_timedwait",           "pthread_cond_signal",
    "pthread_attr_init",       "pthread_attr_destroy",  "pthread_attr_setstacksize",            "pthread_kill",                      "pthread_self",                     "sysconf",                               "getenv",                                 "open",                             "pread",
    "close",                   "flock",                 "mkdir",                                "fopen",                             "fwrite",                           "fclose",                                "memset_pattern16",                       "pthread_cond_broadcast",           "dlopen",
    "dlsym",                   "arc4random_buf",        "realpath",
    // The IO pool (hostlib/io, design 0010): files, picked-file reads and child processes.
                                "__divti3",                          "__getdirentries64",                "__ulock_wait2",                         "__ulock_wake",                           "chdir",                            "close$NOCANCEL",
    "dup2",                    "environ",               "execve",                               "faccessat",                         "fcntl",                            "fork",                                  "fstatat",                                "fsync",                            "getpid",
    "getrlimit",               "kill",                  "mkdirat",                              "nanosleep",                         "openat",                           "pipe",                                  "poll",                                   "pthread_attr_setguardsize",        "pthread_join",
    "read",                    "renameat",              "setpgid",                              "unlinkat",                          "wait4",
    // TCP and TLS (hostlib/net, design 0010): sockets, and what `std.Io.Threaded` of its DNS and
    // connect links.
                               "_NSGetExecutablePath",                  "accept",                                 "bind",                             "clock_getres",
    "connect",                 "fchdir",                "fchmod",                               "fchmodat",                          "fchown",                           "fcopyfile",                             "freeaddrinfo",                           "fstat",                            "ftruncate",
    "futimens",                "getaddrinfo",           "getcwd",                               "getsockname",                       "if_nametoindex",                   "ioctl",                                 "isatty",                                 "linkat",                           "listen",
    "lseek",                   "posix_spawn",           "posix_spawn_file_actions_addchdir_np", "posix_spawn_file_actions_addclose", "posix_spawn_file_actions_adddup2", "posix_spawn_file_actions_addfchdir_np", "posix_spawn_file_actions_addinherit_np", "posix_spawn_file_actions_destroy", "posix_spawn_file_actions_init",
    "posix_spawnattr_destroy", "posix_spawnattr_init",  "posix_spawnattr_setflags",             "posix_spawnattr_setpgroup",         "preadv",                           "pthread_threadid_np",                   "pwrite",                                 "pwritev",                          "readlinkat",
    "readv",                   "realpath$DARWIN_EXTSN", "recvfrom",                             "recvmsg",                           "renameatx_np",                     "sendfile",                              "sendmsg",                                "sendto",                           "setsockopt",
    "shutdown",                "sigemptyset",           "socket",                               "socketpair",                        "symlinkat",                        "sysctlbyname",                          "utimensat",                              "writev",
    "rename",
};
/// Defined by the library.
const DEFINED = [_][]const u8{
    "boink_engine_start",            "boink_engine_dispatch",        "boink_engine_fire",            "boink_engine_timer",         "boink_engine_left",
    "boink_engine_live",             "boink_engine_live_blocks",     "boink_engine_ops",             "boink_engine_arena",         "boink_engine_ops_clear",
    "boink_engine_render",           "boink_engine_check_report",    "boink_engine_deinit",          "boink_engine_http_done",     "roc_alloc",
    "roc_dealloc",                   "roc_realloc",                  "roc_dbg",                      "roc_expect_failed",          "roc_crashed",
    "roc_timer",                     "roc_cancel",                   "roc_fail",                     "roc_log",                    "roc_edit",
    "roc_call",                      "roc_write",                    "roc_model",                    "roc_env",                    "roc_start",
    "roc_cancel_key",                "roc_settle",                   "roc_work",                     "roc_work_take",              "boink_engine_work_done",
    "boink_engine_storage_put",      "boink_engine_storage_adopt",   "boink_engine_storage_changed", "boink_engine_file_add",      "boink_engine_save_done",
    "roc_dev",                       "boink_engine_dev_on",          "boink_engine_dev_poll",        "boink_engine_dev_save",      "boink_engine_dev_place",
    "boink_engine_dev_error",        "boink_engine_frame_state",     "boink_engine_frame_vsync",     "boink_engine_frame_visible", "boink_engine_clipboard_done",
    "boink_engine_keep_running",     "boink_engine_folder_done",     "boink_engine_desktop_done",    "roc_grants",                 "boink_engine_element_refused", "boink_engine_file_path",
    "boink_engine_redirect_allowed", "boink_engine_granted_origins", "boink_engine_media_done",
    "boink_engine_host", "boink_engine_input", "boink_engine_pads", "boink_engine_key_labels", "boink_engine_app", "boink_engine_surface_place", "roc_services", "boink_engine_socket", "boink_engine_sockets",
};

const Syms = struct {
    undef: std.StringArrayHashMapUnmanaged(void) = .empty,
    def: std.StringArrayHashMapUnmanaged(void) = .empty,
    objects: usize = 0,
    tagged: usize = 0,
};

fn rd(comptime T: type, b: []const u8, off: usize) T {
    return std.mem.readInt(T, b[off..][0..@sizeOf(T)], .little);
}

/// The external symbols of one Mach-O 64 object (`nm -g` view).
fn machO(gpa: std.mem.Allocator, obj: []const u8, out: *Syms) !void {
    if (obj.len < 32 or rd(u32, obj, 0) != 0xfeedfacf) return;
    out.objects += 1;
    const ncmds = rd(u32, obj, 16);
    var off: usize = 32;
    for (0..ncmds) |_| {
        const cmd = rd(u32, obj, off);
        const size = rd(u32, obj, off + 4);
        if (cmd == 0x32) { // LC_BUILD_VERSION
            const platform = rd(u32, obj, off + 8);
            if (platform != opts.platform) return error.WrongPlatform;
            out.tagged += 1;
        }
        if (cmd == 0x2) { // LC_SYMTAB
            const symoff = rd(u32, obj, off + 8);
            const nsyms = rd(u32, obj, off + 12);
            const stroff = rd(u32, obj, off + 16);
            for (0..nsyms) |k| {
                const e = symoff + k * 16;
                const strx = rd(u32, obj, e);
                const ty = obj[e + 4];
                const value = rd(u64, obj, e + 8);
                if (ty & 0xe0 != 0 or ty & 0x01 == 0) continue; // a debug entry, or not external
                const name0 = std.mem.sliceTo(obj[stroff + strx ..], 0);
                const name = if (name0.len > 0 and name0[0] == '_') name0[1..] else name0;
                const undef = ty & 0x0e == 0 and value == 0;
                try (if (undef) &out.undef else &out.def).put(gpa, name, {});
            }
        }
        off += size;
    }
}

/// Every member of an ar archive (BSD `#1/len` names and GNU names).
fn archive(gpa: std.mem.Allocator, lib: []const u8, out: *Syms) !void {
    if (!std.mem.startsWith(u8, lib, "!<arch>\n")) return error.NotAnArchive;
    var off: usize = 8;
    while (off + 60 <= lib.len) {
        const hdr = lib[off..][0..60];
        const size = try std.fmt.parseInt(usize, std.mem.trim(u8, hdr[48..58], " "), 10);
        var data = lib[off + 60 ..][0..size];
        const name = std.mem.trim(u8, hdr[0..16], " ");
        if (std.mem.startsWith(u8, name, "#1/")) {
            const n = try std.fmt.parseInt(usize, name[3..], 10);
            data = data[n..];
        }
        try machO(gpa, data, out);
        off += 60 + size + (size & 1);
    }
}

fn inList(name: []const u8, list: []const []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, x, name)) return true;
    return false;
}

test "libboink_engine.a (Darwin): undefined symbols are Roc entry points, host callbacks and libSystem names" {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var syms: Syms = .{};
    try archive(gpa, LIB, &syms);
    try tt.expect(syms.objects > 0);
    try tt.expect(syms.tagged > 0);
    // The Darwin branch of `io.exclusive!` (tasks.zig): the lock directory under `$HOME`.
    try tt.expect(std.mem.indexOf(u8, LIB, "/boink-locks") != null);
    var bad: usize = 0;
    // The report goes to stderr only when the check fails: a passing test that writes to
    // stderr makes `zig build` print a "failed command" line although the step succeeded.
    var report: std.ArrayList(u8) = .empty;
    try report.print(gpa, "\nlibboink_engine.a: {d} Mach-O objects, {d} defined, undefined:\n", .{ syms.objects, syms.def.count() });
    for (syms.undef.keys()) |name| {
        if (syms.def.contains(name)) continue;
        const group = if (inList(name, &ROC_ENTRIES)) "roc entry" else if (inList(name, &HOST_CALLBACKS)) "host callback" else if (inList(name, &LIBSYSTEM)) "libSystem" else blk: {
            bad += 1;
            break :blk "NOT ALLOWED";
        };
        try report.print(gpa, "  {s} ({s})\n", .{ name, group });
    }
    // The macOS library (PLATFORM_MACOS, 1) loads libboink_gpu and libboink_media. On iOS the host
    // gives the tables of the static libraries that the app is linked with.
    if (syms.undef.contains("dlopen") != (opts.platform == 1)) {
        try report.print(gpa, "  the loader of the libraries (dlopen) is {s}\n", .{if (opts.platform == 1) "missing" else "in an iOS library"});
        bad += 1;
    }
    for (DEFINED) |name| {
        if (!syms.def.contains(name)) {
            try report.print(gpa, "  missing definition: {s}\n", .{name});
            bad += 1;
        }
    }
    if (bad != 0) std.debug.print("{s}", .{report.items});
    try tt.expectEqual(@as(usize, 0), bad);
}
