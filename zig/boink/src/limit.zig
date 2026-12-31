//! The programs that boink starts (roc, the plugin runner, tools, npm, another boink): how much memory and
//! time they may take, and their end when boink ends.
//!
//! One thread looks at them each 100 ms, from the first one on.
//!
//! | Limit | Variable | Without it |
//! |---|---|---|
//! | The memory of roc with its children | `BOINK_ROC_MEMORY_MB` | 8 GB or three quarters of the RAM, whichever is less, but not below 3 GB |
//! | The time of one run of roc | `BOINK_ROC_SECONDS` | 20 minutes |
//! | One build of `boink dev`, with its plugins | `BOINK_DEV_SECONDS` | 300 s |
//!
//! `boink run` has none of them for the app that runs. A plugin has its own limits (runner.zig).
//!
//! At a limit, and on SIGINT, SIGTERM or SIGHUP, the thread stops each program with all its children and then
//! ends boink. So nothing after the stop can start roc again. In `boink dev` (`session`) a
//! signal stops the programs only, and boink ends by itself.
//!
//! | System | The children of a program | Its memory |
//! |---|---|---|
//! | Linux | `/proc/PID/task/*/children` | the resident pages |
//! | macOS | `proc_listchildpids` | the physical footprint |
//! | Windows | a job object, which also ends them when boink is killed | the working sets |
//!
//! On Linux and macOS the programs go on when boink itself gets SIGKILL.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const diagm = @import("diag.zig");
const Child = std.process.Child;

const os = builtin.os.tag;
const gpa = std.heap.smp_allocator;
const Pid = if (os == .windows) u32 else std.posix.pid_t;
const look_ms = 100;

/// The title of the message at a limit. `boink dev` looks for it.
pub const title = "ROC LIMIT";

/// `boink dev` tells the boink of a build the seconds that it has.
pub const build_seconds = "BOINK_BUILD_SECONDS";

/// A program, for its limits and for the message at one.
pub const About = struct {
    /// | Kind | Limits |
    /// |---|---|
    /// | `roc` | memory and time |
    /// | `boink` | its memory counts with that of roc. Its own thread looks at the time of its roc |
    /// | `app` | none: the app of `boink run`. At a signal it has 5 s to end by itself |
    /// | `tool` | none here |
    kind: enum { roc, boink, app, tool } = .tool,
    /// As "`roc build`".
    name: []const u8,
    /// The file that the message names.
    file: []const u8 = "Build.roc",
    /// What the author can look at.
    hint: []const u8 = "",
};

const Entry = struct {
    /// On Windows the job object.
    id: if (os == .windows) windows.HANDLE else Pid,
    about: About,
    began: i64,
};

const State = struct {
    mutex: Io.Mutex = .init,
    some: Io.Condition = .init,
    entries: std.AutoArrayHashMapUnmanaged(Child.Id, Entry) = .empty,
    has_thread: bool = false,
    is_session: bool = false,
    began: i64 = 0,
    memory_max: u64 = 0,
    roc_seconds: i64 = 20 * 60,
    /// Where `roc_seconds` is from, for the message.
    seconds_name: []const u8 = "BOINK_ROC_SECONDS",
    /// 0: no such limit.
    build_seconds: i64 = 0,
};

var state: State = .{};
var signal: std.atomic.Value(u32) = .init(0);

/// Once, at the start of boink.
pub fn init(io: Io, env: *const std.process.Environ.Map) void {
    state.began = now(io);
    const ram = std.process.totalSystemMemory() catch 0;
    state.memory_max = if (number(env, "BOINK_ROC_MEMORY_MB")) |mb| mb *| 1_000_000 else memoryMax(ram);
    if (number(env, "BOINK_ROC_SECONDS")) |s| state.roc_seconds = seconds(s);
    if (number(env, build_seconds)) |s| state.build_seconds = seconds(s);
}

/// `boink dev`: a signal stops the programs and not boink. `notify` tells of the signal, and no program starts after it.
pub fn session() void {
    state.is_session = true;
}

/// From a signal handler too.
pub fn notify(sig: u32) void {
    signal.store(sig, .seq_cst);
}

/// `name` gives a shorter time to roc. It cannot give a longer one.
pub fn shorten(n: u32, name: []const u8) void {
    if (n >= state.roc_seconds) return;
    state.roc_seconds = n;
    state.seconds_name = name;
}

pub fn devSeconds(env: *const std.process.Environ.Map) i64 {
    return seconds(number(env, "BOINK_DEV_SECONDS") orelse 300);
}

fn memoryMax(ram: u64) u64 {
    if (ram == 0) return 8_000_000_000;
    return @max(3_000_000_000, @min(8_000_000_000, ram / 4 * 3));
}

/// Null for a text that is no number, and for 0.
fn number(env: *const std.process.Environ.Map, name: []const u8) ?u64 {
    const n = std.fmt.parseInt(u64, env.get(name) orelse return null, 10) catch return null;
    return if (n == 0) null else n;
}

fn seconds(n: u64) i64 {
    return @intCast(@min(n, 1 << 32));
}

fn now(io: Io) i64 {
    return @intCast(@divFloor(Io.Clock.awake.now(io).toNanoseconds(), std.time.ns_per_s / 1000));
}

pub const SpawnError = std.process.SpawnError || error{Stopped};

/// `std.process.spawn`. End it with `wait` or `kill` of this file.
pub fn spawn(io: Io, about: About, options: std.process.SpawnOptions) SpawnError!Child {
    try holdAtSignal(io);
    state.mutex.lockUncancelable(io);
    defer state.mutex.unlock(io);
    if (!state.has_thread) {
        if (!state.is_session) catchSignals();
        const thread = std.Thread.spawn(.{ .stack_size = 1 << 20 }, look, .{io}) catch return error.SystemResources;
        thread.detach();
        state.has_thread = true;
    }
    state.entries.ensureUnusedCapacity(gpa, 1) catch return error.SystemResources;
    var child = try std.process.spawn(io, options);
    const id = if (os == .windows) windows.jobOf(child.id.?) orelse {
        child.kill(io);
        return error.SystemResources;
    } else child.id.?;
    state.entries.putAssumeCapacity(child.id.?, .{ .id = id, .about = about, .began = now(io) });
    state.some.signal(io);
    return child;
}

/// After a signal the thread ends boink, so nothing starts a program or tells of the end of one. In a session: an error.
fn holdAtSignal(io: Io) error{Stopped}!void {
    if (signal.load(.seq_cst) == 0) return;
    if (state.is_session) return error.Stopped;
    while (true) io.sleep(.fromMilliseconds(look_ms), .awake) catch {};
}

/// `Child.wait`.
pub fn wait(io: Io, child: *Child) Child.WaitError!Child.Term {
    // The number of a program stays its own until `Child.wait`, so the thread stops no other program.
    if (os != .windows) waitEnded(child.id.?);
    const id = child.id.?;
    if (os != .windows) forget(io, id, false);
    defer if (os == .windows) forget(io, id, false);
    const term = try child.wait(io);
    holdAtSignal(io) catch {};
    return term;
}

/// `Child.kill`, with all children of the program.
pub fn kill(io: Io, child: *Child) void {
    if (child.id) |id| forget(io, id, true);
    child.kill(io);
}

fn forget(io: Io, id: Child.Id, do_stop: bool) void {
    state.mutex.lockUncancelable(io);
    defer state.mutex.unlock(io);
    const e = state.entries.fetchSwapRemove(id) orelse return;
    if (do_stop) stopTree(e.value.id);
    if (os == .windows) windows.close(e.value.id);
}

/// `std.process.run`. After its `timeout` no child of the program lives.
pub fn run(a: std.mem.Allocator, io: Io, about: About, options: std.process.RunOptions) (std.process.RunError || SpawnError || Child.WaitError)!std.process.RunResult {
    var child = try spawn(io, about, .{
        .argv = options.argv,
        .cwd = options.cwd,
        .environ_map = options.environ_map,
        .create_no_window = options.create_no_window,
        .stdin = .ignore,
        .stdout = .pipe,
        .stderr = .pipe,
    });
    var buffer: Io.File.MultiReader.Buffer(2) = undefined;
    var readers: Io.File.MultiReader = undefined;
    readers.init(a, io, buffer.toStreams(), &.{ child.stdout.?, child.stderr.? });
    // The kill first: on Windows `deinit` waits for the reads of a live program.
    defer {
        kill(io, &child);
        readers.deinit();
    }
    const deadline = options.timeout.toDeadline(io);
    while (readers.fill(options.reserve_amount, deadline)) |_| {
        for ([_]Io.Limit{ options.stdout_limit, options.stderr_limit }, 0..) |max, i|
            if (max.toInt()) |n| if (readers.reader(i).buffered().len > n) return error.StreamTooLong;
    } else |err| switch (err) {
        error.EndOfStream => {},
        else => |e| return e,
    }
    try readers.checkAnyError();
    const term = try wait(io, &child);
    const stdout = try readers.toOwnedSlice(0);
    errdefer a.free(stdout);
    return .{ .term = term, .stdout = stdout, .stderr = try readers.toOwnedSlice(1) };
}

/// The end of boink: no program that it started goes on.
pub fn end(io: Io) void {
    state.mutex.lockUncancelable(io);
    defer state.mutex.unlock(io);
    for (state.entries.values()) |e| stopTree(e.id);
}

// ---------------------------------------------------------------- the thread

const Reason = enum { memory, roc_time, build_time };

fn look(io: Io) void {
    while (true) {
        state.mutex.lockUncancelable(io);
        // Out of a session it goes on, because boink itself ends at a signal here.
        while (state.is_session and state.entries.count() == 0) state.some.waitUncancelable(io, &state.mutex);
        state.mutex.unlock(io);
        io.sleep(.fromMilliseconds(look_ms), .awake) catch {};
        const sig = signal.load(.seq_cst);
        if (sig != 0 and !state.is_session) letAppEnd(io, sig);
        state.mutex.lockUncancelable(io);
        if (sig != 0) {
            for (state.entries.values()) |e| stopTree(e.id);
            // With the lock: no other thread can start a program or go on after the end of one.
            if (!state.is_session) endBySignal(sig);
        } else if (!state.is_session) if (atLimit(io)) |at| {
            for (state.entries.values()) |e| stopTree(e.id);
            tell(io, at.entry, at.why) catch {};
            std.process.exit(1);
        };
        state.mutex.unlock(io);
    }
}

fn atLimit(io: Io) ?struct { entry: Entry, why: Reason } {
    if (state.entries.count() == 0) return null;
    const at = now(io);
    var sum: u64 = 0;
    var most: u64 = 0;
    var largest: ?Entry = null;
    for (state.entries.values()) |e| if (e.about.kind == .roc or e.about.kind == .boink) {
        if (e.about.kind == .roc and at - e.began > state.roc_seconds * 1000) return .{ .entry = e, .why = .roc_time };
        const bytes = memoryOf(e.id);
        sum += bytes;
        if (largest == null or bytes > most) {
            most = bytes;
            largest = e;
        }
    };
    if (largest) |e| if (sum > state.memory_max) return .{ .entry = e, .why = .memory };
    if (state.build_seconds > 0 and at - state.began > state.build_seconds * 1000)
        return .{ .entry = largest orelse state.entries.values()[0], .why = .build_time };
    return null;
}

fn tell(io: Io, e: Entry, why: Reason) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    const a = arena.allocator();
    const file = e.about.file;
    var d: diagm.Diag = .{ .gpa = a, .file = file, .src = Io.Dir.cwd().readFileAlloc(io, file, a, .limited(16 << 20)) catch "" };
    const text = try message(a, e.about, why, .{ .memory_max = state.memory_max, .roc_seconds = state.roc_seconds, .seconds_name = state.seconds_name, .build_seconds = state.build_seconds, .ran = @divFloor(now(io) - e.began, 1000) });
    d.report(0, title, "{s}", .{text}) catch {};
    try Io.File.stderr().writeStreamingAll(io, d.out.items);
}

const Numbers = struct { memory_max: u64, roc_seconds: i64, seconds_name: []const u8, build_seconds: i64, ran: i64 };

fn message(a: std.mem.Allocator, about: About, why: Reason, n: Numbers) ![]const u8 {
    const what = switch (why) {
        .memory => try std.fmt.allocPrint(a, "{s} took more than {d}.{d} GB of memory, so boink stopped it.", .{ about.name, n.memory_max / 1_000_000_000, n.memory_max / 100_000_000 % 10 }),
        .roc_time => try std.fmt.allocPrint(a, "{s} did not end within {d} s, so boink stopped it.", .{ about.name, n.roc_seconds }),
        .build_time => try std.fmt.allocPrint(a, "The build did not end within {d} s, the limit of boink dev, so boink stopped {s}, which ran for {d} s.", .{ n.build_seconds, about.name, n.ran }),
    };
    const name = switch (why) {
        .memory => "BOINK_ROC_MEMORY_MB",
        .roc_time => n.seconds_name,
        .build_time => "BOINK_DEV_SECONDS",
    };
    return std.fmt.allocPrint(a, "{s} {s}{s}{s} sets another limit.", .{ what, about.hint, if (about.hint.len > 0) " " else "", name });
}

/// The app of `boink run` has 5 s to end by itself. A terminal gave it the SIGINT already.
fn letAppEnd(io: Io, sig: u32) void {
    if (os == .windows) return;
    var waited: u32 = 0;
    while (waited < 5000) : (waited += 50) {
        {
            state.mutex.lockUncancelable(io);
            defer state.mutex.unlock(io);
            const app = for (state.entries.values()) |e| {
                if (e.about.kind == .app) break e;
            } else return;
            if (waited == 0 and sig != @backingInt(std.posix.SIG.INT)) {
                var list: Pids = .empty;
                defer list.deinit(gpa);
                tree(app.id, &list) catch {};
                for (list.items) |pid| std.posix.kill(pid, @fromBackingInt(@intCast(sig))) catch {};
            }
        }
        io.sleep(.fromMilliseconds(50), .awake) catch {};
    }
}

fn catchSignals() void {
    if (os == .windows) return;
    for ([_]std.posix.SIG{ .INT, .TERM, .HUP }) |sig| {
        var old: std.posix.Sigaction = undefined;
        std.posix.sigaction(sig, null, &old);
        if (old.handler.handler == std.posix.SIG.IGN) continue;
        std.posix.sigaction(sig, &.{ .handler = .{ .handler = onSignal }, .mask = std.posix.sigemptyset(), .flags = std.posix.SA.RESTART }, null);
    }
}

fn onSignal(sig: std.posix.SIG) callconv(.c) void {
    notify(@intCast(@backingInt(sig)));
}

/// The caller of boink sees that a signal ended it.
fn endBySignal(sig: u32) noreturn {
    if (os != .windows) {
        const s: std.posix.SIG = @fromBackingInt(@intCast(sig));
        std.posix.sigaction(s, &.{ .handler = .{ .handler = std.posix.SIG.DFL }, .mask = std.posix.sigemptyset(), .flags = 0 }, null);
        std.posix.kill(if (os == .linux) std.os.linux.getpid() else std.c.getpid(), s) catch {};
    }
    std.process.exit(@intCast(@min(128 + sig, 255)));
}

// ---------------------------------------------------------------- the system

const Pids = std.ArrayList(Pid);

/// Stop a program with all its children. SIGSTOP comes first, so that none starts another one meanwhile.
fn stopTree(id: @FieldType(Entry, "id")) void {
    if (os == .windows) return windows.stop(id);
    var list: Pids = .empty;
    defer list.deinit(gpa);
    var stopped: usize = 0;
    for (0..20) |_| {
        list.clearRetainingCapacity();
        tree(id, &list) catch break;
        if (list.items.len == stopped) break;
        stopped = list.items.len;
        for (list.items) |pid| std.posix.kill(pid, .STOP) catch {};
    }
    if (list.items.len == 0) std.posix.kill(id, .KILL) catch {};
    for (list.items) |pid| std.posix.kill(pid, .KILL) catch {};
}

fn memoryOf(id: @FieldType(Entry, "id")) u64 {
    if (os == .windows) return windows.memory(id);
    var list: Pids = .empty;
    defer list.deinit(gpa);
    tree(id, &list) catch return 0;
    var sum: u64 = 0;
    for (list.items) |pid| sum += if (os == .linux) linux.memory(pid) else darwin.memory(pid);
    return sum;
}

/// `root` and all below it.
fn tree(root: Pid, list: *Pids) !void {
    try list.append(gpa, root);
    var i: usize = 0;
    while (i < list.items.len) : (i += 1) {
        const pid = list.items[i];
        if (os == .linux) try linux.children(pid, list) else try darwin.children(pid, list);
    }
}

fn waitEnded(pid: Pid) void {
    if (os == .linux) {
        const l = std.os.linux;
        var info: l.siginfo_t = undefined;
        while (l.errno(l.waitid(.PID, pid, &info, l.W.EXITED | l.W.NOWAIT, null)) == .INTR) {}
    } else if (os != .windows) {
        var info: std.c.siginfo_t = undefined;
        while (darwin.waitid(1, @intCast(pid), &info, darwin.WEXITED | darwin.WNOWAIT) != 0 and std.c._errno().* == @backingInt(std.c.E.INTR)) {}
    }
}

const linux = struct {
    fn open(path: [*:0]const u8, dir: bool) ?i32 {
        const l = std.os.linux;
        const got = l.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true, .DIRECTORY = dir }, 0);
        return if (l.errno(got) == .SUCCESS) @intCast(got) else null;
    }

    fn read(path: [*:0]const u8, buf: []u8) []const u8 {
        const l = std.os.linux;
        const fd = open(path, false) orelse return "";
        defer _ = l.close(fd);
        var len: usize = 0;
        while (len < buf.len) {
            const got = l.read(fd, buf[len..].ptr, buf.len - len);
            if (l.errno(got) != .SUCCESS or got == 0) break;
            len += got;
        }
        return buf[0..len];
    }

    fn memory(pid: Pid) u64 {
        var path: [64]u8 = undefined;
        var buf: [256]u8 = undefined;
        var words = std.mem.tokenizeScalar(u8, read(std.fmt.bufPrintSentinel(&path, "/proc/{d}/statm", .{pid}, 0) catch return 0, &buf), ' ');
        _ = words.next();
        return (std.fmt.parseInt(u64, words.next() orelse return 0, 10) catch 0) * std.heap.pageSize();
    }

    /// The numbers in the names of the entries of `path`.
    fn numbers(path: [*:0]const u8, list: *Pids) !void {
        const l = std.os.linux;
        const fd = open(path, true) orelse return;
        defer _ = l.close(fd);
        var buf: [4096]u8 align(8) = undefined;
        while (true) {
            const got = l.getdents64(fd, &buf, buf.len);
            if (l.errno(got) != .SUCCESS or got == 0) return;
            var at: usize = 0;
            while (at < got) {
                const row: *align(1) l.dirent64 = @ptrCast(&buf[at]);
                at += row.reclen;
                const name = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&row.name)), 0);
                try list.append(gpa, std.fmt.parseInt(Pid, name, 10) catch continue);
            }
        }
    }

    fn children(pid: Pid, list: *Pids) !void {
        var path: [64]u8 = undefined;
        var tasks: Pids = .empty;
        defer tasks.deinit(gpa);
        try numbers(try std.fmt.bufPrintSentinel(&path, "/proc/{d}/task", .{pid}, 0), &tasks);
        for (tasks.items) |task| {
            const file = try std.fmt.bufPrintSentinel(&path, "/proc/{d}/task/{d}/children", .{ pid, task }, 0);
            var buf: [16 << 10]u8 = undefined;
            const text = read(file, &buf);
            if (text.len == 0 and !hasChildrenFile()) return childrenByParent(pid, list);
            var words = std.mem.tokenizeScalar(u8, text, ' ');
            while (words.next()) |w| try list.append(gpa, std.fmt.parseInt(Pid, w, 10) catch continue);
        }
    }

    /// A kernel can come without it.
    fn hasChildrenFile() bool {
        const S = struct {
            var has: ?bool = null;
        };
        return S.has orelse {
            const fd = open("/proc/thread-self/children", false);
            if (fd) |x| _ = std.os.linux.close(x);
            S.has = fd != null;
            return fd != null;
        };
    }

    fn childrenByParent(parent: Pid, list: *Pids) !void {
        var all: Pids = .empty;
        defer all.deinit(gpa);
        try numbers("/proc", &all);
        for (all.items) |pid| {
            var path: [64]u8 = undefined;
            var buf: [512]u8 = undefined;
            const text = read(try std.fmt.bufPrintSentinel(&path, "/proc/{d}/stat", .{pid}, 0), &buf);
            // `PID (NAME) STATE PARENT`: the name can have spaces and brackets.
            const after = std.mem.lastIndexOfScalar(u8, text, ')') orelse continue;
            var words = std.mem.tokenizeScalar(u8, text[after + 1 ..], ' ');
            _ = words.next();
            if ((std.fmt.parseInt(Pid, words.next() orelse continue, 10) catch continue) == parent) try list.append(gpa, pid);
        }
    }
};

const darwin = struct {
    const WEXITED = 4;
    const WNOWAIT = 0x20;
    /// `rusage_info_v0` of sys/resource.h.
    const Usage = extern struct { uuid: [16]u8, times: [5]u64, wired: u64, resident: u64, footprint: u64, start: u64, exit: u64 };

    extern "c" fn proc_listchildpids(parent: Pid, buffer: *anyopaque, size: c_int) c_int;
    extern "c" fn proc_pid_rusage(pid: Pid, flavor: c_int, out: *Usage) c_int;
    extern "c" fn waitid(kind: c_int, id: c_uint, info: *std.c.siginfo_t, options: c_int) c_int;

    fn memory(pid: Pid) u64 {
        var usage: Usage = undefined;
        return if (proc_pid_rusage(pid, 0, &usage) == 0) usage.footprint else 0;
    }

    fn children(pid: Pid, list: *Pids) !void {
        // It fills the front. The zeros behind tell the end, whether the answer counts numbers or bytes.
        var buf: [1024]Pid = @splat(0);
        if (proc_listchildpids(pid, &buf, @sizeOf(@TypeOf(buf))) <= 0) return;
        for (buf) |child| if (child > 0) try list.append(gpa, child);
    }
};

const windows = struct {
    const HANDLE = std.os.windows.HANDLE;
    const BasicLimits = extern struct { process_time: i64, job_time: i64, flags: u32, min_set: usize, max_set: usize, processes: u32, affinity: usize, priority: u32, scheduling: u32 };
    const Limits = extern struct { basic: BasicLimits, io: [6]u64, process_memory: usize, job_memory: usize, peak_process: usize, peak_job: usize };
    const Ids = extern struct { assigned: u32, count: u32, ids: [1024]usize };
    const Counters = extern struct { size: u32, faults: u32, peak_set: usize, set: usize, quotas: [4]usize, page_file: usize, peak_page_file: usize };
    const kill_on_close = 0x2000;
    const query_limited = 0x1000;

    extern "kernel32" fn CreateJobObjectW(security: ?*anyopaque, name: ?[*:0]const u16) callconv(.winapi) ?HANDLE;
    extern "kernel32" fn AssignProcessToJobObject(job: HANDLE, process: HANDLE) callconv(.winapi) c_int;
    extern "kernel32" fn SetInformationJobObject(job: HANDLE, class: c_int, info: *const anyopaque, size: u32) callconv(.winapi) c_int;
    extern "kernel32" fn QueryInformationJobObject(job: HANDLE, class: c_int, info: *anyopaque, size: u32, got: ?*u32) callconv(.winapi) c_int;
    extern "kernel32" fn TerminateJobObject(job: HANDLE, code: u32) callconv(.winapi) c_int;
    extern "kernel32" fn OpenProcess(access: u32, inherit: c_int, id: u32) callconv(.winapi) ?HANDLE;
    extern "kernel32" fn CloseHandle(handle: HANDLE) callconv(.winapi) c_int;
    extern "kernel32" fn K32GetProcessMemoryInfo(process: HANDLE, out: *Counters, size: u32) callconv(.winapi) c_int;

    /// A job with the program `process`. Its children come into the job too.
    fn jobOf(process: HANDLE) ?HANDLE {
        const job = CreateJobObjectW(null, null) orelse return null;
        var limits = std.mem.zeroes(Limits);
        limits.basic.flags = kill_on_close;
        if (SetInformationJobObject(job, 9, &limits, @sizeOf(Limits)) == 0) {
            close(job);
            return null;
        }
        // A program that ended already cannot come into a job.
        _ = AssignProcessToJobObject(job, process);
        return job;
    }

    fn stop(job: HANDLE) void {
        _ = TerminateJobObject(job, 1);
    }

    fn close(handle: HANDLE) void {
        _ = CloseHandle(handle);
    }

    fn memory(job: HANDLE) u64 {
        var list: Ids = undefined;
        list.count = 0;
        // With more programs than places it fills the places.
        _ = QueryInformationJobObject(job, 3, &list, @sizeOf(Ids), null);
        var sum: u64 = 0;
        for (list.ids[0..@min(list.count, list.ids.len)]) |id| {
            const process = OpenProcess(query_limited, 0, @intCast(id)) orelse continue;
            defer close(process);
            var counters = std.mem.zeroes(Counters);
            counters.size = @sizeOf(Counters);
            if (K32GetProcessMemoryInfo(process, &counters, @sizeOf(Counters)) != 0) sum += counters.set;
        }
        return sum;
    }
};

// ---------------------------------------------------------------- tests

const testing = std.testing;

test "memoryMax: three quarters of the RAM, between 3 and 8 GB" {
    for ([_][2]u64{ .{ 0, 8_000_000_000 }, .{ 2_000_000_000, 3_000_000_000 }, .{ 4_000_000_000, 3_000_000_000 }, .{ 8_000_000_000, 6_000_000_000 }, .{ 64_000_000_000, 8_000_000_000 } }) |x|
        try testing.expectEqual(x[1], memoryMax(x[0]));
}

test "message: what was stopped, why, and the variable" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const about: About = .{ .name = "`roc build`", .file = "app.roc", .hint = "Look." };
    const n: Numbers = .{ .memory_max = 6_250_000_000, .roc_seconds = 1200, .seconds_name = "BOINK_ROC_SECONDS", .build_seconds = 300, .ran = 280 };
    const wanted = [_][]const u8{
        "`roc build` took more than 6.2 GB of memory, so boink stopped it. Look. BOINK_ROC_MEMORY_MB sets another limit.",
        "`roc build` did not end within 1200 s, so boink stopped it. Look. BOINK_ROC_SECONDS sets another limit.",
        "The build did not end within 300 s, the limit of boink dev, so boink stopped `roc build`, which ran for 280 s. Look. BOINK_DEV_SECONDS sets another limit.",
    };
    for (wanted, std.enums.values(Reason)) |text, why| try testing.expectEqualStrings(text, try message(arena.allocator(), about, why, n));
}

/// A program with a child. On Linux and macOS both ignore the signals that a program can ignore.
const family: []const []const u8 = if (os == .windows)
    &.{ "cmd.exe", "/d", "/c", "ping -n 60 127.0.0.1 >NUL" }
else
    &.{ "/bin/sh", "-c", "trap '' INT TERM HUP; sleep 60 & echo $!; wait" };

test "kill: a program and its child end, and memoryOf counts both" {
    const io = testing.io;
    var child = try spawn(io, .{ .name = "family" }, .{ .argv = family, .stdin = .ignore, .stdout = .pipe, .stderr = .ignore });
    const id = state.entries.get(child.id.?).?.id;
    var grandchild: Pid = if (os == .windows) undefined else 0;
    if (os == .windows) {
        try io.sleep(.fromMilliseconds(500), .awake);
        var list: windows.Ids = undefined;
        list.count = 0;
        _ = windows.QueryInformationJobObject(id, 3, &list, @sizeOf(windows.Ids), null);
        try testing.expect(list.count >= 2);
    } else {
        var buf: [32]u8 = undefined;
        var reader = child.stdout.?.readerStreaming(io, &buf);
        grandchild = try std.fmt.parseInt(Pid, std.mem.trim(u8, try reader.interface.takeDelimiterExclusive('\n'), " "), 10);
        var list: Pids = .empty;
        defer list.deinit(gpa);
        try tree(id, &list);
        try testing.expectEqualSlices(Pid, &.{ id, grandchild }, list.items);
        const one = if (os == .linux) linux.memory(id) else darwin.memory(id);
        try testing.expect(one > 0 and memoryOf(id) > one);
    }
    // Both hold the pipe, so it ends when both have ended.
    child.stdout.?.close(io);
    child.stdout = null;
    kill(io, &child);
    try testing.expectEqual(0, state.entries.count());
    if (os != .windows) {
        // The system needs a moment to take the ended program away.
        for (0..200) |_| {
            std.posix.kill(grandchild, @fromBackingInt(0)) catch return;
            var path: [64]u8 = undefined;
            var text: [256]u8 = undefined;
            if (os == .linux and std.mem.indexOf(u8, linux.read(try std.fmt.bufPrintSentinel(&path, "/proc/{d}/stat", .{grandchild}, 0), &text), ") Z ") != null) return;
            try io.sleep(.fromMilliseconds(20), .awake);
        }
        return error.ChildLives;
    }
}

test "childrenByParent finds what the children file has" {
    if (os != .linux) return error.SkipZigTest;
    const io = testing.io;
    var child = try spawn(io, .{ .name = "sleep" }, .{ .argv = &.{ "/bin/sleep", "60" }, .stdin = .ignore, .stdout = .ignore, .stderr = .ignore });
    defer kill(io, &child);
    var list: Pids = .empty;
    defer list.deinit(gpa);
    try linux.childrenByParent(std.os.linux.getpid(), &list);
    try testing.expect(std.mem.indexOfScalar(Pid, list.items, child.id.?) != null);
}

test "run: a time limit ends the child too, so the read of the pipe ends" {
    const io = testing.io;
    const began = now(io);
    try testing.expectError(error.Timeout, run(testing.allocator, io, .{ .name = "family" }, .{ .argv = family, .timeout = .{ .duration = .{ .raw = .fromMilliseconds(300), .clock = .awake } } }));
    try testing.expect(now(io) - began < 20_000);
    try testing.expectEqual(0, state.entries.count());
}
