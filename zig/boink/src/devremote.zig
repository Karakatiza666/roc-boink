//! `boink dev` on a phone, an emulator or a simulator (docs/MOBILE_DEV_DESIGN.md 2 to 4): the
//! `Remote` part of dev.zig's loop. Android through adb, the iOS simulator through `xcrun simctl`.
//!
//! | Step           | Android (adb, app id `dev.boink.host`)                          | iOS simulator (`xcrun simctl`)                     |
//! |----------------|-----------------------------------------------------------------|----------------------------------------------------|
//! | device         | `adb devices`: `--device=SERIAL`, `ANDROID_SERIAL`, the only one | `simctl list -j devices booted`: UDID or name      |
//! | target         | `getprop ro.product.cpu.abi`: arm64glibc or x64glibc             | arm64mac                                           |
//! | host libraries | checkout: `tools/zig/zig build android-release` (GPU app: `-Dgpu`) | checkout: `zig build ios-engine anim-test`, `ios.sh live-host sim` |
//! | link           | `apk.sh link ABI ENGINE_A JNI_A APP_A DIR`: `next.so`            | `ios.sh link sim APP_A next.app --bundle-id ...`, `--scheme $URL_SCHEME` |
//! | host           | debug APK, assembled and installed when `host.stamp` differs     | in the `.app`                                      |
//! | files          | `files/boink-dev/` through `adb shell -T run-as` (stdin)         | `Library/boink-dev/` of the data container (a Mac directory) |
//! | `assets/`      | `files.list` there tells what it has; a tar of the others, then `dev-files/` | the same files, copied               |
//! | stop           | `dev-state.quit`, `pidof` until empty (5 s), then `am force-stop` | `dev-state.quit`, the launch ends (5 s), then `simctl terminate`; the first start: an app that runs (`launchctl list`) ends the same way |
//! | start          | `am start -W ... --es boink.dev.build N`; `logcat --pid` to the terminal | `simctl launch --console-pty` with `SIMCTL_CHILD_BOINK_DEV_*`; its output without CR; a launch that ends with no app output failed, a silent app that runs started |
//!
//! iOS: `ios.sh link` marks a copy of the archive for the simulator with `BOINK=<this boink>`
//! (`boink ios-retag`). The app does not delete an old quit file: each start does. `simctl
//! install` moves the app's data container, so its path is asked again after each install.
//!
//! Android, an app that uses core `GpuDevice` (the mark of apk.sh in its archive): `apk.sh link`
//! gets `lib/<abi>/libboink_gpu.a`, and `apk.sh gpu-lib` puts `libwgpu_native.so` and its license
//! list into the host APK (`WGPU_DIR`; a checkout: `zig-out/android/wgpu`, a bundle: `wgpu/`).
//!
//! Each start removes `dev-specs` and `dev-state.quit` first (the engine never deletes the quit
//! file). Files reach the app through a temporary name and a rename; the library is `0444`
//! before the rename (Android refuses to load a writable file in a future version).
//! Test hooks: `ADB=PATH` (the adb binary; a fake one in tests), `XCRUN=PATH` (also lets
//! `--host=ios` run off macOS), `IOS_SH=PATH` (the iOS link script in place of the platform's),
//! and dev.zig's `BOINK_DEV_LINK` in place of the link.

const std = @import("std");
const Io = std.Io;
const FileHash = @import("file_hash.zig").FileHash;
const builtin = @import("builtin");
const askm = @import("ask.zig");
const stage = @import("stage.zig");
const devmod = @import("dev.zig");
const gpu_mark = @import("macosgpu.zig").mark;

pub const Kind = enum { android, ios };

/// The application id of every Android dev app (one dev app on a device at a time).
pub const android_id = "dev.boink.host";
/// The bundle id of every iOS dev app (`ios.sh link --bundle-id`).
pub const ios_id = "dev.boink.host";
/// The directory of the dev files, relative to the app's data directory (`run-as` starts there).
const android_dir = "files/boink-dev";

/// The result of a device pick: a device, or why there is none.
pub const Pick = union(enum) {
    ok: []const u8,
    none,
    /// The serials (UDIDs) of two or more.
    many: []const []const u8,
    /// `--device=ID` is not in the list.
    missing: []const u8,
    /// The one device is not ready: its serial and its state (`offline`, `unauthorized`, ...).
    state: struct { id: []const u8, state: []const u8 },
};

/// The device of `adb devices` output `text`: `want` (from `--device=` or `ANDROID_SERIAL`), else
/// the only one.
pub fn pickAdb(a: std.mem.Allocator, text: []const u8, want: ?[]const u8) !Pick {
    var ids: std.ArrayList([]const u8) = .empty;
    var states: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const l = std.mem.trim(u8, raw, " \t\r");
        if (l.len == 0 or std.mem.startsWith(u8, l, "List of devices") or l[0] == '*') continue;
        var it = std.mem.tokenizeAny(u8, l, " \t");
        const id = it.next() orelse continue;
        const st = it.rest();
        try ids.append(a, id);
        try states.append(a, if (st.len == 0) "unknown" else st);
    }
    var at: ?usize = null;
    if (want) |w| {
        for (ids.items, 0..) |id, i| if (std.mem.eql(u8, id, w)) {
            at = i;
        };
        if (at == null) return .{ .missing = w };
    } else switch (ids.items.len) {
        0 => return .none,
        1 => at = 0,
        else => return .{ .many = ids.items },
    }
    const i = at.?;
    if (!std.mem.eql(u8, states.items[i], "device")) return .{ .state = .{ .id = ids.items[i], .state = states.items[i] } };
    return .{ .ok = ids.items[i] };
}

/// The Roc target of an Android ABI (`ro.product.cpu.abi`); null: boink dev does not run it.
pub fn abiTarget(abi: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, abi, "arm64-v8a")) return "arm64glibc";
    if (std.mem.eql(u8, abi, "x86_64")) return "x64glibc";
    return null;
}

/// The device shell command that writes stdin into `files/boink-dev/<name>` through `<name>.tmp`
/// and a rename. `lib`: the app's library, read-only before the rename, and the start's clean
/// (no `dev-specs` and `dev-assets` of the old build, no quit file) in the same call.
pub fn putCommand(a: std.mem.Allocator, name: []const u8, lib: bool) ![]const u8 {
    const d = android_dir;
    const clean = if (lib) "rm -f " ++ d ++ "/dev-specs " ++ d ++ "/dev-state.quit " ++ d ++ "/dev-assets " ++ d ++ "/dev-assets-taken && " else "";
    const mode = if (lib) try std.fmt.allocPrint(a, "chmod 0444 {s}/{s}.tmp && ", .{ d, name }) else "";
    return std.fmt.allocPrint(a, "run-as " ++ android_id ++ " sh -c '{s}mkdir -p " ++ d ++ " && rm -f " ++ d ++ "/{s}.tmp && cat > " ++ d ++ "/{s}.tmp && {s}mv -f " ++ d ++ "/{s}.tmp " ++ d ++ "/{s}'", .{ clean, name, name, mode, name, name });
}

/// The device shell command that takes a tar from stdin (`sendTar`) into `files/boink-dev/`: new files of
/// `assets/` for `dev-files/`, and `<name>.new` of the list and of the message. Each process of the
/// device costs about 20 ms, so the command starts few. `all`: the files replace the folder. `gone`:
/// the tar has the names to remove. The list is empty until all is written, so after a stop in
/// between the next session sends all. `seq`: the running app gets the message `dev-assets`, and the
/// command prints its answer (`dev-assets-taken`) when it comes within 5 s.
pub fn filesCommand(a: std.mem.Allocator, all: bool, gone: bool, seq: u32) ![]const u8 {
    const clean = if (all) "rm -rf dev-files && " else "";
    const drop = if (gone) "(cd dev-files && xargs -0 rm -f < ../gone) && " else "";
    const send = if (seq == 0) "" else "mv -f dev-assets.new dev-assets && ";
    const wait = if (seq == 0) "" else try std.fmt.allocPrint(a, " && n=0 && while [ $n -lt 100 ] && pidof " ++ android_id ++ " > /dev/null; do if [ -f dev-assets-taken ]; then read -r s t < dev-assets-taken; if [ \"$s\" = {d} ]; then echo \"taken $t\"; break; fi; fi; sleep 0.05; n=$((n+1)); done", .{seq});
    return std.fmt.allocPrint(a, "run-as " ++ android_id ++ " sh -c '([ -d " ++ android_dir ++ " ] || mkdir -p " ++ android_dir ++ ") && cd " ++ android_dir ++ " && : > files.list && {s}tar -xf - && {s}{s}mv -f files.list.new files.list{s}'", .{ clean, drop, send, wait });
}

/// The device shell command that gives the running app the ask on stdin and prints `dev-answer`.
pub fn askCommand(a: std.mem.Allocator, ms: i64) ![]const u8 {
    return std.fmt.allocPrint(a, "run-as " ++ android_id ++ " sh -c 'cd " ++ android_dir ++ " && rm -f dev-answer && cat > dev-ask.tmp && mv -f dev-ask.tmp dev-ask && n=0 && while [ $n -lt {d} ] && pidof " ++ android_id ++ " > /dev/null; do if [ -f dev-answer ]; then cat dev-answer; break; fi; sleep 0.05; n=$((n+1)); done; rm -f dev-ask dev-answer'", .{@divTrunc(ms, 50)});
}

/// The app has no file of `assets/`: nothing of an app before it stays.
const no_files_command = "run-as " ++ android_id ++ " sh -c 'cd " ++ android_dir ++ " && rm -rf files.list dev-files'";

/// Files of `assets/` with a hash of their bytes, by path.
pub const FileSet = std.StringArrayHashMapUnmanaged(u64);

/// The files below `dir`, sorted by path.
fn hashFiles(a: std.mem.Allocator, io: Io, dir_path: []const u8) !FileSet {
    var out: FileSet = .empty;
    var dir = Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch return out;
    defer dir.close(io);
    var walk = try dir.walk(a);
    defer walk.deinit();
    while (try walk.next(io)) |e| {
        if (e.kind != .file) continue;
        const data = try dir.readFileAlloc(io, e.path, std.heap.page_allocator, .limited(1 << 30));
        defer std.heap.page_allocator.free(data);
        const path = try a.dupe(u8, e.path);
        std.mem.replaceScalar(u8, path, std.fs.path.sep, '/');
        try out.put(a, path, FileHash.hash(0, data));
    }
    const Paths = struct {
        keys: []const []const u8,
        pub fn lessThan(s: @This(), x: usize, y: usize) bool {
            return std.mem.lessThan(u8, s.keys[x], s.keys[y]);
        }
    };
    out.sort(Paths{ .keys = out.keys() });
    return out;
}

/// `files.list` on the device: a line `HASH PATH` for each file.
pub fn listText(a: std.mem.Allocator, files: *const FileSet) ![]const u8 {
    var w: Io.Writer.Allocating = .init(a);
    for (files.keys(), files.values()) |path, hash| try w.writer.print("{x} {s}\n", .{ hash, path });
    return w.written();
}

pub fn readList(a: std.mem.Allocator, text: []const u8) !FileSet {
    var out: FileSet = .empty;
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |l| {
        const at = std.mem.indexOfScalar(u8, l, ' ') orelse continue;
        try out.put(a, l[at + 1 ..], std.fmt.parseInt(u64, l[0..at], 16) catch continue);
    }
    return out;
}

/// The device shell command at a stop: an empty `dev-error` (no overlay on the next build), and,
/// when the app runs, the quit file (the engine's poll saves the model, then the app ends).
pub fn stopCommand(quit: bool) []const u8 {
    const d = android_dir;
    const base = "run-as " ++ android_id ++ " sh -c 'mkdir -p " ++ d ++ " && : > " ++ d ++ "/dev-error";
    return if (quit) base ++ " && : > " ++ d ++ "/dev-state.quit'" else base ++ "'";
}

/// `adb shell` arguments that start build `n` (the debug host reads the extra into `BOINK_DEV_BUILD`).
pub fn startArgs(a: std.mem.Allocator, n: u32) ![]const []const u8 {
    const out = try a.alloc([]const u8, 9);
    out[0..8].* = .{ "shell", "am", "start", "-W", "-n", android_id ++ "/.MainActivity", "--es", "boink.dev.build" };
    out[8] = try std.fmt.allocPrint(a, "{d}", .{n});
    return out;
}

/// `xcrun` arguments after `simctl` that start the app and show its output.
pub fn launchArgs(udid: []const u8) [5][]const u8 {
    return .{ "launch", "--console-pty", "--terminate-running-process", udid, ios_id };
}

/// `ios.sh` arguments that link the app archive for the simulator. `scheme` (`URL_SCHEME`, as
/// for apk.sh): the links that the app opens; "" none.
pub fn linkArgs(a: std.mem.Allocator, script: []const u8, archive: []const u8, out: []const u8, scheme: []const u8) ![]const []const u8 {
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(a, &.{ "bash", script, "link", "sim", archive, out, "--bundle-id", ios_id, "--name", "BoinkDev" });
    if (scheme.len > 0) try argv.appendSlice(a, &.{ "--scheme", scheme });
    return argv.items;
}

/// The app runs, by `launchctl list` of the simulator: a line with a pid and its UIKit label.
pub fn simRuns(list: []const u8) bool {
    var lines = std.mem.splitScalar(u8, list, '\n');
    while (lines.next()) |l| {
        if (std.mem.indexOf(u8, l, "UIKitApplication:" ++ ios_id ++ "[") == null) continue;
        // A job that does not run has "-" for its pid.
        if (l.len > 0 and std.ascii.isDigit(l[0])) return true;
    }
    return false;
}

/// `text` without the CRs of the pty's line ends, in place.
pub fn stripCr(text: []u8) []u8 {
    var n: usize = 0;
    for (text) |c| {
        if (c == '\r') continue;
        text[n] = c;
        n += 1;
    }
    return text[0..n];
}

/// The line of `am start` output that says it failed (`Error: ...`, `Error type 3`), or null.
pub fn startError(out: []const u8) ?[]const u8 {
    var lines = std.mem.splitScalar(u8, out, '\n');
    while (lines.next()) |raw| {
        const l = std.mem.trim(u8, raw, " \t\r");
        if (std.mem.startsWith(u8, l, "Error") or std.mem.startsWith(u8, l, "Exception")) return l;
    }
    return null;
}

/// The message for a pick that gave no device (Android).
pub fn adbPickMessage(a: std.mem.Allocator, p: Pick, devices_text: []const u8) ![]const u8 {
    return switch (p) {
        .ok => "",
        .none => "boink dev: no Android device or emulator (adb devices is empty): start an emulator (emulator -avd NAME) or connect a phone with USB debugging",
        .many => |ids| try std.fmt.allocPrint(a, "boink dev: {d} Android devices ({s}): give --device=SERIAL", .{ ids.len, try std.mem.join(a, ", ", ids) }),
        .missing => |w| blk: {
            const all = try pickAdb(a, devices_text, null);
            const listed: []const u8 = switch (all) {
                .none => "adb devices is empty",
                .many => |ids| try std.mem.join(a, ", ", ids),
                .ok => |id| id,
                .state => |s| s.id,
                .missing => "",
            };
            break :blk try std.fmt.allocPrint(a, "boink dev: no Android device {s} ({s})", .{ w, listed });
        },
        .state => |s| if (std.mem.eql(u8, s.state, "unauthorized"))
            try std.fmt.allocPrint(a, "boink dev: {s} is unauthorized: accept the USB debugging prompt on the phone", .{s.id})
        else
            try std.fmt.allocPrint(a, "boink dev: {s} is {s} (adb devices)", .{ s.id, s.state }),
    };
}

/// A booted iOS simulator of `simctl list -j devices` output: `want` (a UDID or a name), else the
/// only booted one. Runtimes other than iOS (watchOS, tvOS) do not count.
pub fn pickSim(a: std.mem.Allocator, json: []const u8, want: ?[]const u8) !Pick {
    const parsed = std.json.parseFromSliceLeaky(std.json.Value, a, json, .{}) catch return .none;
    var ids: std.ArrayList([]const u8) = .empty;
    var names: std.ArrayList([]const u8) = .empty;
    const devs = (if (parsed == .object) parsed.object.get("devices") else null) orelse return .none;
    if (devs != .object) return .none;
    var it = devs.object.iterator();
    while (it.next()) |e| {
        if (std.mem.indexOf(u8, e.key_ptr.*, ".iOS-") == null or e.value_ptr.* != .array) continue;
        for (e.value_ptr.array.items) |d| {
            if (d != .object) continue;
            const st = strField(d, "state") orelse continue;
            if (!std.mem.eql(u8, st, "Booted")) continue;
            try ids.append(a, strField(d, "udid") orelse continue);
            try names.append(a, strField(d, "name") orelse "");
        }
    }
    if (want) |w| {
        for (ids.items, names.items) |id, n| if (std.mem.eql(u8, id, w) or std.mem.eql(u8, n, w)) return .{ .ok = id };
        return .{ .missing = w };
    }
    return switch (ids.items.len) {
        0 => .none,
        1 => .{ .ok = ids.items[0] },
        else => .{ .many = ids.items },
    };
}

/// The first available iPhone of the newest iOS runtime in `simctl list -j devices available`
/// output (for the message when no simulator is booted), or null.
pub fn suggestSim(a: std.mem.Allocator, json: []const u8) ?[]const u8 {
    const parsed = std.json.parseFromSliceLeaky(std.json.Value, a, json, .{}) catch return null;
    const devs = (if (parsed == .object) parsed.object.get("devices") else null) orelse return null;
    if (devs != .object) return null;
    var best: ?[]const u8 = null;
    var best_v: [3]u32 = .{ 0, 0, 0 };
    var it = devs.object.iterator();
    while (it.next()) |e| {
        const at = std.mem.indexOf(u8, e.key_ptr.*, ".iOS-") orelse continue;
        if (e.value_ptr.* != .array) continue;
        var v: [3]u32 = .{ 0, 0, 0 };
        var parts = std.mem.splitScalar(u8, e.key_ptr.*[at + ".iOS-".len ..], '-');
        var k: usize = 0;
        while (parts.next()) |p| : (k += 1) {
            if (k < 3) v[k] = std.fmt.parseInt(u32, p, 10) catch 0;
        }
        if (best != null and std.mem.order(u32, &v, &best_v) != .gt) continue;
        for (e.value_ptr.array.items) |d| {
            if (d != .object) continue;
            const n = strField(d, "name") orelse continue;
            if (d.object.get("isAvailable")) |av| if (av == .bool and !av.bool) continue;
            if (!std.mem.startsWith(u8, n, "iPhone")) continue;
            best = n;
            best_v = v;
            break;
        }
    }
    return best;
}

/// The message for a pick that gave no simulator. `available`: `simctl list -j devices available`.
pub fn simPickMessage(a: std.mem.Allocator, p: Pick, available: []const u8) ![]const u8 {
    return switch (p) {
        .ok => "",
        .none => if (suggestSim(a, available)) |n|
            try std.fmt.allocPrint(a, "boink dev: no booted iOS simulator: xcrun simctl boot \"{s}\"", .{n})
        else
            "boink dev: no booted iOS simulator: xcrun simctl boot NAME (xcrun simctl list devices available)",
        .many => |ids| try std.fmt.allocPrint(a, "boink dev: {d} booted iOS simulators ({s}): give --device=UDID", .{ ids.len, try std.mem.join(a, ", ", ids) }),
        .missing => |w| try std.fmt.allocPrint(a, "boink dev: no booted iOS simulator {s} (xcrun simctl list devices booted)", .{w}),
        .state => |s| try std.fmt.allocPrint(a, "boink dev: {s} is {s}", .{ s.id, s.state }),
    };
}

fn strField(v: std.json.Value, name: []const u8) ?[]const u8 {
    const f = v.object.get(name) orelse return null;
    return if (f == .string) f.string else null;
}

/// The adb binary: `ADB`, else `$ANDROID_HOME/platform-tools/adb`, else `adb` on the PATH.
pub fn adbPath(a: std.mem.Allocator, env: *const std.process.Environ.Map) ![]const u8 {
    if (env.get("ADB")) |p| return p;
    if (env.get("ANDROID_HOME")) |h| return std.fs.path.join(a, &.{ h, "platform-tools", "adb" });
    return "adb";
}

/// The output of a tool run: its exit, and stdout then stderr.
const Ran = struct { ok: bool, out: []const u8 };

/// The output of `simctl launch --console-pty` (the app's) to boink's stdout without CR, on a
/// thread; simctl's own messages (stderr) to stderr. Lives as long as the launch child.
const Console = struct {
    io: Io,
    out: Io.File,
    err: Io.File,
    /// The app wrote something: the launch worked.
    started: std.atomic.Value(bool) = .init(false),
    stop: std.atomic.Value(bool) = .init(false),
    thread: std.Thread = undefined,
    /// The end of simctl's stderr, for the message when the app did not start.
    tail: [1024]u8 = undefined,
    tail_len: usize = 0,

    fn run(c: *Console) void {
        const posix = std.posix;
        var fds = [_]posix.pollfd{
            .{ .fd = c.out.handle, .events = posix.POLL.IN, .revents = 0 },
            .{ .fd = c.err.handle, .events = posix.POLL.IN, .revents = 0 },
        };
        var buf: [4096]u8 = undefined;
        // Until both pipes end; after `stop`, until nothing is left to read.
        while (fds[0].fd >= 0 or fds[1].fd >= 0) {
            const n = posix.poll(&fds, 50) catch break;
            if (n == 0) {
                if (c.stop.load(.seq_cst)) break;
                continue;
            }
            for (&fds, 0..) |*f, i| {
                if (f.fd < 0 or f.revents == 0) continue;
                const got = posix.read(f.fd, &buf) catch 0;
                if (got == 0) {
                    f.fd = -1;
                    continue;
                }
                const text = stripCr(buf[0..got]);
                // The host's own lines are the app's too, on whichever stream they come.
                if (i == 1 and std.mem.indexOf(u8, text, "[host]") != null) c.started.store(true, .seq_cst);
                if (i == 0) {
                    Io.File.stdout().writeStreamingAll(c.io, text) catch {};
                    c.started.store(true, .seq_cst);
                } else {
                    Io.File.stderr().writeStreamingAll(c.io, text) catch {};
                    c.remember(text);
                }
            }
        }
    }

    fn remember(c: *Console, text: []const u8) void {
        const t_ = if (text.len > c.tail.len) text[text.len - c.tail.len ..] else text;
        const drop = (c.tail_len + t_.len) -| c.tail.len;
        std.mem.copyForwards(u8, c.tail[0 .. c.tail_len - drop], c.tail[drop..c.tail_len]);
        c.tail_len -= drop;
        @memcpy(c.tail[c.tail_len..][0..t_.len], t_);
        c.tail_len += t_.len;
    }

    /// After the child ended (or was killed): the rest of its output, then the pipes close.
    fn end(c: *Console) void {
        c.stop.store(true, .seq_cst);
        c.thread.join();
        c.out.close(c.io);
        c.err.close(c.io);
    }
};

/// Run `argv` with `stdin_path` (or nothing) on its stdin; null when it could not start.
fn runTool(a: std.mem.Allocator, io: Io, argv: []const []const u8, stdin_path: ?[]const u8, seconds: i64) !?Ran {
    return runEnv(a, io, argv, stdin_path, null, seconds);
}

fn runEnv(a: std.mem.Allocator, io: Io, argv: []const []const u8, stdin_path: ?[]const u8, environ: ?*const std.process.Environ.Map, seconds: i64) !?Ran {
    var in_file: ?Io.File = null;
    if (stdin_path) |p| in_file = Io.Dir.cwd().openFile(io, p, .{}) catch return null;
    defer if (in_file) |f| f.close(io);
    var child = std.process.spawn(io, .{
        .argv = argv,
        .stdin = if (in_file) |f| .{ .file = f } else .ignore,
        .stdout = .pipe,
        .stderr = .pipe,
        .environ_map = environ,
    }) catch return null;
    var mbuf: Io.File.MultiReader.Buffer(2) = undefined;
    var mr: Io.File.MultiReader = undefined;
    mr.init(a, io, mbuf.toStreams(), &.{ child.stdout.?, child.stderr.? });
    // The kill first: on Windows `deinit` waits for the reads of a live tool (after the time limit).
    defer {
        child.kill(io);
        mr.deinit();
    }
    const timeout: Io.Timeout = .{ .duration = .{ .raw = .fromSeconds(seconds), .clock = .awake } };
    while (mr.fill(64, timeout)) |_| {} else |err| switch (err) {
        error.EndOfStream => {},
        else => return .{ .ok = false, .out = @errorName(err) },
    }
    mr.checkAnyError() catch |e| return .{ .ok = false, .out = @errorName(e) };
    const term = try child.wait(io);
    const out = try std.mem.concat(a, u8, &.{ try mr.toOwnedSlice(0), try mr.toOwnedSlice(1) });
    return .{ .ok = term == .exited and term.exited == 0, .out = out };
}

/// What a device run can end with: a message was given and the session ends with this code.
pub const Stop = error{DevStop};

/// One device for a session.
pub const Remote = struct {
    kind: Kind,
    io: Io,
    env: *std.process.Environ.Map,
    /// Lives as long as the session (paths, the serial).
    a: std.mem.Allocator,
    /// adb or xcrun.
    tool: []const u8,
    /// The adb serial or the simulator's UDID.
    serial: []const u8 = "",
    /// Android: `arm64-v8a` or `x86_64`.
    abi: []const u8 = "",
    /// `<app dir>/.boink/<app>/<host>` (absolute).
    out: []const u8 = "",
    /// The app's platform line (a path, relative to the app directory, or a URL).
    platform: []const u8 = "",
    app_dir: []const u8 = "",
    /// Do not build the host libraries or the host APK.
    no_host_build: bool = false,
    /// The program of the last link: Android `next.so` (the stripped library), iOS `next.app`.
    made: []const u8 = "",
    /// The app archive of the last build (the build's output).
    archive: []const u8 = "",
    /// Android: the app of the last build uses core GpuDevice; the host APK on the device was
    /// made for such an app; the checkout's GPU libraries were built in this session.
    gpu: bool = false,
    host_gpu: bool = false,
    gpu_built: bool = false,
    /// The host APK is on the device (checked once each session).
    host_ready: bool = false,
    /// iOS: `Library/boink-dev` of the app's data container.
    state_dir: []const u8 = "",
    /// iOS: the output of the launch child.
    console: ?*Console = null,
    /// Android: `logcat --pid`; iOS: `simctl launch --console-pty` (the app's output).
    child: ?std.process.Child = null,
    /// A start was tried: the app can run, so the session's end stops it.
    launched: bool = false,
    /// The build that runs (0: none of this session), and the number of starts.
    running: u32 = 0,
    starts: u32 = 0,
    /// The files of `assets/` that the device has (null: not read yet), in `a`.
    on_device: ?FileSet = null,
    /// The number of the last `dev-assets`, and what the app said to it.
    seq: u32 = 0,
    took: enum { unknown, yes, no } = .unknown,
    /// The last write of files failed, and the screen says it.
    unsent: bool = false,
    /// The exit code of the session after `error.DevStop`.
    code: u8 = 0,

    /// The tool, the device and its target, before any build. Null: a message was given, exit 2.
    pub fn open(a: std.mem.Allocator, io: Io, env: *std.process.Environ.Map, kind: Kind, want: ?[]const u8) !?Remote {
        switch (kind) {
            .android => {
                const adb_bin = try adbPath(a, env);
                const listed = try runTool(a, io, &.{ adb_bin, "devices" }, null, 30) orelse {
                    try say(io, "boink dev: cannot run adb ({s}): set ADB or ANDROID_HOME\n", .{adb_bin});
                    return null;
                };
                if (!listed.ok) {
                    try say(io, "boink dev: adb devices failed: {s}\n", .{std.mem.trim(u8, listed.out, " \n\r")});
                    return null;
                }
                const p = try pickAdb(a, listed.out, want orelse env.get("ANDROID_SERIAL"));
                if (p != .ok) {
                    try say(io, "{s}\n", .{try adbPickMessage(a, p, listed.out)});
                    return null;
                }
                var r: Remote = .{ .kind = kind, .io = io, .env = env, .a = a, .tool = adb_bin, .serial = p.ok };
                const got = try r.adb(a, &.{ "shell", "getprop", "ro.product.cpu.abi" }, null, 30);
                r.abi = std.mem.trim(u8, if (got) |g| g.out else "", " \t\r\n");
                if (abiTarget(r.abi) == null) {
                    try say(io, "boink dev: {s} is {s}; boink dev runs arm64-v8a and x86_64 devices\n", .{ r.serial, if (r.abi.len == 0) "of an unknown ABI" else r.abi });
                    return null;
                }
                return r;
            },
            .ios => {
                const xcrun = env.get("XCRUN") orelse blk: {
                    if (!builtin.os.tag.isDarwin()) {
                        try say(io, "boink dev: --host=ios needs macOS with Xcode (xcrun simctl)\n", .{});
                        return null;
                    }
                    break :blk "xcrun";
                };
                const listed = try runTool(a, io, &.{ xcrun, "simctl", "list", "-j", "devices", "booted" }, null, 60) orelse {
                    try say(io, "boink dev: --host=ios needs macOS with Xcode (xcrun simctl)\n", .{});
                    return null;
                };
                const p = if (listed.ok) try pickSim(a, listed.out, want) else Pick.none;
                if (p != .ok) {
                    const avail = try runTool(a, io, &.{ xcrun, "simctl", "list", "-j", "devices", "available" }, null, 60);
                    try say(io, "{s}\n", .{try simPickMessage(a, p, if (avail) |v| v.out else "")});
                    return null;
                }
                // `ios.sh` calls `boink ios-retag` too: this boink.
                try env.put("BOINK", try std.process.executablePathAlloc(io, a));
                return .{ .kind = kind, .io = io, .env = env, .a = a, .tool = xcrun, .serial = p.ok, .abi = "arm64" };
            },
        }
    }

    /// The `--target=` of the builds.
    pub fn target(r: *const Remote) []const u8 {
        return switch (r.kind) {
            .android => abiTarget(r.abi).?,
            .ios => "arm64mac",
        };
    }

    /// `adb -s SERIAL args...`; null when adb could not start.
    fn adb(r: *const Remote, a: std.mem.Allocator, args: []const []const u8, stdin_path: ?[]const u8, seconds: i64) !?Ran {
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(a, &.{ r.tool, "-s", r.serial });
        try argv.appendSlice(a, args);
        return runTool(a, r.io, argv.items, stdin_path, seconds);
    }

    /// `xcrun simctl args...`.
    fn simctl(r: *const Remote, a: std.mem.Allocator, args: []const []const u8, seconds: i64) !?Ran {
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(a, &.{ r.tool, "simctl" });
        try argv.appendSlice(a, args);
        return runTool(a, r.io, argv.items, null, seconds);
    }

    /// The platform's directory when the app names a path platform (a checkout), else null.
    fn checkout(r: *const Remote, a: std.mem.Allocator) !?[]const u8 {
        if (stage.isUrl(r.platform)) return null;
        const cwd_abs = try std.process.currentPathAlloc(r.io, a);
        return try std.fs.path.resolveAlloc(a, &.{ cwd_abs, r.app_dir, std.fs.path.dirname(r.platform) orelse "." });
    }

    /// Before the first build: the host libraries of a checkout (`--no-host-build`: they are
    /// there). Null when done, else the exit code (a message was given).
    pub fn prepare(r: *Remote) !?u8 {
        if (r.no_host_build) return null;
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const pdir = try r.checkout(a) orelse return null;
        const root = try std.fs.path.resolveAlloc(a, &.{ pdir, "..", ".." });
        const zig = r.env.get("ZIG") orelse try std.fs.path.join(a, &.{ root, "tools", "zig", "zig" });
        switch (r.kind) {
            .android => return r.hostStep(root, "tools/zig/zig build android-release", &.{ zig, "build", "android-release" }),
            // The libraries of `ios.sh link`: the engine, the animation parser and the Swift host.
            .ios => {
                if (try r.hostStep(root, "tools/zig/zig build ios-engine anim-test", &.{ zig, "build", "ios-engine", "anim-test" })) |code| return code;
                const script = r.iosScript(try std.fs.path.join(a, &.{ root, "scripts", "ios.sh" }));
                return r.hostStep(root, "scripts/ios.sh live-host sim", &.{ "bash", script, "live-host", "sim" });
            },
        }
    }

    /// One build of host libraries in the checkout `root`. Null when done, else the exit code.
    fn hostStep(r: *Remote, root: []const u8, what: []const u8, argv: []const []const u8) !?u8 {
        try say(r.io, "boink dev: {s}\n", .{what});
        var child = std.process.spawn(r.io, .{ .argv = argv, .cwd = .{ .path = root }, .stdout = .ignore, .environ_map = r.env }) catch |e| {
            try say(r.io, "boink dev: cannot run {s}: {s} (give --no-host-build)\n", .{ argv[0], @errorName(e) });
            return 2;
        };
        const term = try child.wait(r.io);
        if (!(term == .exited and term.exited == 0)) {
            try say(r.io, "boink dev: {s} failed\n", .{what});
            return 1;
        }
        return null;
    }

    /// The directory of the platform's link kit: Android `apk.sh`, `host/` and the archives
    /// (`lib`); iOS `ios.sh`. A checkout or the bundle in Roc's cache (after the first build).
    const Kit = struct { script: []const u8, dir: []const u8, lib: []const u8, wgpu: []const u8 = "" };

    fn iosScript(r: *const Remote, script: []const u8) []const u8 {
        return r.env.get("IOS_SH") orelse script;
    }

    fn kit(r: *const Remote, a: std.mem.Allocator) !?Kit {
        if (try r.checkout(a)) |pdir| {
            const root = try std.fs.path.resolveAlloc(a, &.{ pdir, "..", ".." });
            return switch (r.kind) {
                .android => .{ .script = try std.fs.path.join(a, &.{ pdir, "apk.sh" }), .dir = pdir, .lib = try std.fs.path.join(a, &.{ root, "zig-out", "android", r.abi, "lib" }), .wgpu = try std.fs.path.join(a, &.{ root, "zig-out", "android", "wgpu" }) },
                .ios => .{ .script = r.iosScript(try std.fs.path.join(a, &.{ root, "scripts", "ios.sh" })), .dir = pdir, .lib = "" },
            };
        }
        const hash = stage.urlHash(r.platform) orelse return null;
        const top = try stage.cacheDir(a, r.env, hash) orelse return null;
        const dir = try std.fs.path.join(a, &.{ top, @tagName(r.kind) });
        return switch (r.kind) {
            .android => .{ .script = try std.fs.path.join(a, &.{ dir, "apk.sh" }), .dir = dir, .lib = try std.fs.path.join(a, &.{ dir, "lib", r.abi }), .wgpu = try std.fs.path.join(a, &.{ dir, "wgpu" }) },
            .ios => .{ .script = r.iosScript(try std.fs.path.join(a, &.{ dir, "ios.sh" })), .dir = dir, .lib = "" },
        };
    }

    /// The host APK of this app dir has wgpu-native for the ABI (apk.sh gpu-lib puts it in the APK
    /// as `lib/<abi>/libwgpu_native.so`; the APK's zip names are not compressed). False: no APK.
    fn apkHasGpu(r: *const Remote, a: std.mem.Allocator) !bool {
        const apk = try std.fs.path.join(a, &.{ r.out, "host", "outputs", "apk", "debug", "app-debug.apk" });
        const data = Io.Dir.cwd().readFileAlloc(r.io, apk, a, .limited(512 << 20)) catch |e| switch (e) {
            error.FileNotFound => return false,
            else => return e,
        };
        var buf: [128]u8 = undefined;
        const name = std.fmt.bufPrint(&buf, "lib/{s}/libwgpu_native.so", .{r.abi}) catch return false;
        return std.mem.indexOf(u8, data, name) != null;
    }

    /// The archive `path` holds the mark of `GpuDevice.open!` (apk.sh's rule).
    fn usesGpu(r: *const Remote, a: std.mem.Allocator, path: []const u8) !bool {
        const data = Io.Dir.cwd().readFileAlloc(r.io, path, a, .limited(512 << 20)) catch |e| switch (e) {
            error.FileNotFound => return false,
            else => return e,
        };
        return std.mem.indexOf(u8, data, gpu_mark) != null;
    }

    /// Android, a GPU app of a checkout: `libboink_gpu.a` and wgpu-native, built once a session
    /// (`-Dgpu` downloads wgpu-native, and its license list needs cargo). False: the build failed.
    fn gpuHost(r: *Remote, a: std.mem.Allocator) !bool {
        if (r.no_host_build or r.gpu_built) return true;
        const pdir = try r.checkout(a) orelse return true;
        const root = try std.fs.path.resolveAlloc(a, &.{ pdir, "..", ".." });
        const zig = r.env.get("ZIG") orelse try std.fs.path.join(a, &.{ root, "tools", "zig", "zig" });
        if (try r.hostStep(root, "tools/zig/zig build -Dgpu android-release", &.{ zig, "build", "-Dgpu", "android-release" }) != null) return false;
        r.gpu_built = true;
        return true;
    }

    /// Files of `<out>/assets/` changed: the running app gets them.
    pub fn change(r: *Remote) !void {
        r.seq += 1;
        try r.sendFiles(r.seq);
    }

    /// The files of `<out>/assets/` that the device does not have go to it, and the others there go
    /// away. `seq` over 0: the message to the running app; `took` has its answer.
    fn sendFiles(r: *Remote, seq: u32) !void {
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const io = r.io;
        const t0 = Io.Timestamp.now(io, .awake);
        r.took = .unknown;
        // Before the first start there is no container yet, and the start sends the files.
        if (r.kind == .ios and r.state_dir.len == 0) return;
        const dir = try std.fs.path.join(a, &.{ r.out, "assets" });
        const want = try hashFiles(a, io, dir);
        const have = r.on_device orelse blk: {
            const text = switch (r.kind) {
                .android => if (try r.adb(a, &.{ "shell", "run-as " ++ android_id ++ " sh -c 'if [ -f " ++ android_dir ++ "/files.list ]; then cat " ++ android_dir ++ "/files.list; fi'" }, null, 30)) |x| (if (x.ok) x.out else "") else "",
                .ios => Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ r.state_dir, "files.list" }), a, .limited(16 << 20)) catch "",
            };
            r.on_device = try readList(r.a, try r.a.dupe(u8, text));
            break :blk r.on_device.?;
        };
        var new: std.ArrayList([]const u8) = .empty;
        var gone: std.ArrayList([]const u8) = .empty;
        for (want.keys(), want.values()) |path, hash| if (have.get(path) != hash) try new.append(a, path);
        for (have.keys()) |path| if (!want.contains(path)) try gone.append(a, path);
        if (new.items.len + gone.items.len == 0) return;
        // A failure below can leave some of the files.
        r.on_device = .empty;
        const ok = switch (r.kind) {
            .android => try r.sendTar(a, dir, &want, new.items, gone.items, have.count() == 0, seq),
            .ios => try r.copyFiles(a, dir, &want, new.items, gone.items, seq),
        };
        if (!ok) return;
        if (r.unsent) try r.put("dev-error", &.{""});
        r.unsent = false;
        const list = try listText(r.a, &want);
        r.on_device = try readList(r.a, list);
        var bytes: u64 = 0;
        for (new.items) |path| bytes += (try Io.Dir.cwd().statFile(io, try std.fs.path.join(a, &.{ dir, path }), .{})).size;
        try say(io, "boink dev: {d} file{s} of assets/ ({d} KB) to {s} in {d} ms, {d} removed{s}\n", .{ new.items.len, if (new.items.len == 1) "" else "s", (bytes + 1023) / 1024, r.serial, t0.untilNow(io, .awake).toMilliseconds(), gone.items.len, if (seq == 0) "" else switch (r.took) {
            .yes => "; the app has them",
            .no => "",
            .unknown => "; the app does not answer, and reads them when it runs",
        } });
    }

    /// Android: one call of adb with a tar of the new files, the list and the message.
    fn sendTar(r: *Remote, a: std.mem.Allocator, dir: []const u8, want: *const FileSet, new: []const []const u8, gone: []const []const u8, all: bool, seq: u32) !bool {
        const cwd = Io.Dir.cwd();
        const io = r.io;
        const command = if (want.count() == 0 and seq == 0) no_files_command else try filesCommand(a, all, gone.len > 0, seq);
        const local = try std.fs.path.join(a, &.{ r.out, "files.tar" });
        defer cwd.deleteFile(io, local) catch {};
        {
            const file = try cwd.createFile(io, local, .{});
            defer file.close(io);
            var buf: [1 << 16]u8 = undefined;
            var w = file.writerStreaming(io, &buf);
            var tar: std.tar.Writer = .{ .underlying_writer = &w.interface };
            var dirs: std.StringHashMapUnmanaged(void) = .empty;
            try tar.writeDir("dev-files", .{});
            for (new) |path| {
                // The folders of the file, the outer one first.
                for (path, 0..) |c, at| {
                    if (c != '/' or (try dirs.getOrPut(a, path[0..at])).found_existing) continue;
                    try tar.writeDir(try std.fmt.allocPrint(a, "dev-files/{s}", .{path[0..at]}), .{});
                }
                const data = try cwd.readFileAlloc(io, try std.fs.path.join(a, &.{ dir, path }), std.heap.page_allocator, .limited(1 << 30));
                defer std.heap.page_allocator.free(data);
                try tar.writeFileBytes(try std.fmt.allocPrint(a, "dev-files/{s}", .{path}), data, .{});
            }
            try tar.writeFileBytes("gone", try std.mem.join(a, "\x00", gone), .{});
            try tar.writeFileBytes("files.list.new", try listText(a, want), .{});
            if (seq > 0) try tar.writeFileBytes("dev-assets.new", try message(a, seq, new, gone), .{});
            try tar.finishPedantically();
            try w.interface.flush();
        }
        const res = try r.adb(a, &.{ "shell", "-T", command }, local, 300);
        if (res == null or !res.?.ok) {
            const why = if (res) |x| lastLine(x.out) else "adb did not run";
            try say(io, "boink dev: cannot write the files of assets/ on {s}: {s}\n", .{ r.serial, why });
            r.unsent = true;
            try r.put("dev-error", &.{ "The files of assets/ are not on this device, so its models can have no picture:\n", why });
            return false;
        }
        if (std.mem.indexOf(u8, res.?.out, "taken 1") != null) r.took = .yes;
        if (std.mem.indexOf(u8, res.?.out, "taken 0") != null) r.took = .no;
        return true;
    }

    /// iOS: the container of the simulator is a folder of this Mac.
    fn copyFiles(r: *Remote, a: std.mem.Allocator, dir: []const u8, want: *const FileSet, new: []const []const u8, gone: []const []const u8, seq: u32) !bool {
        const cwd = Io.Dir.cwd();
        const io = r.io;
        const to = try std.fs.path.join(a, &.{ r.state_dir, "dev-files" });
        const list = try std.fs.path.join(a, &.{ r.state_dir, "files.list" });
        cwd.deleteFile(io, list) catch |e| if (e != error.FileNotFound) return e;
        for (new) |path| {
            const data = try cwd.readFileAlloc(io, try std.fs.path.join(a, &.{ dir, path }), std.heap.page_allocator, .limited(1 << 30));
            defer std.heap.page_allocator.free(data);
            const full = try std.fs.path.join(a, &.{ to, path });
            try cwd.createDirPath(io, std.fs.path.dirname(full).?);
            const tmp = try std.fmt.allocPrint(a, "{s}.tmp", .{full});
            try cwd.writeFile(io, .{ .sub_path = tmp, .data = data });
            try cwd.rename(tmp, cwd, full, io);
        }
        for (gone) |path| cwd.deleteFile(io, try std.fs.path.join(a, &.{ to, path })) catch |e| if (e != error.FileNotFound) return e;
        if (want.count() == 0 and seq == 0) try cwd.deleteTree(io, to);
        try r.put("files.list", &.{try listText(a, want)});
        if (seq == 0) return true;
        try r.put("dev-assets", &.{try message(a, seq, new, gone)});
        const taken = try std.fs.path.join(a, &.{ r.state_dir, "dev-assets-taken" });
        var k: u32 = 0;
        while (k < 100 and r.child != null) : (k += 1) {
            var buf: [64]u8 = undefined;
            var words = std.mem.tokenizeAny(u8, cwd.readFile(io, taken, &buf) catch "", " \n");
            if ((std.fmt.parseInt(u32, words.next() orelse "", 10) catch 0) == seq) {
                r.took = if (std.mem.eql(u8, words.next() orelse "", "1")) .yes else .no;
                break;
            }
            try io.sleep(.fromMilliseconds(50), .awake);
        }
        return true;
    }

    /// The program of the app archive `archive` into `made`. False: it failed (a message was given).
    pub fn link(r: *Remote, a: std.mem.Allocator, archive: []const u8) !bool {
        const k = try r.kit(a) orelse {
            try say(r.io, "boink dev: cannot find the platform's link script (the platform line {s})\n", .{r.platform});
            return false;
        };
        const cwd = Io.Dir.cwd();
        switch (r.kind) {
            .android => {
                const engine = try std.fs.path.join(a, &.{ k.lib, "libboink_engine.a" });
                const jni = try std.fs.path.join(a, &.{ k.lib, "libboink_jni.a" });
                if (cwd.statFile(r.io, engine, .{})) |_| {} else |_| {
                    try say(r.io, "boink dev: no {s} (run once without --no-host-build)\n", .{engine});
                    return false;
                }
                const dir = try std.fs.path.join(a, &.{ r.out, "link" });
                var argv: std.ArrayList([]const u8) = .empty;
                try argv.appendSlice(a, &.{ "sh", k.script, "link", r.abi, engine, jni, archive, dir });
                if (try r.usesGpu(a, archive)) {
                    if (!try r.gpuHost(a)) return false;
                    const gpu = try std.fs.path.join(a, &.{ k.lib, "libboink_gpu.a" });
                    if (cwd.statFile(r.io, gpu, .{})) |_| {} else |_| {
                        try say(r.io, "boink dev: the app uses core GpuDevice: no {s} (run once without --no-host-build)\n", .{gpu});
                        return false;
                    }
                    try argv.append(a, gpu);
                }
                // The sounds among the files decide which decoder the library has.
                var env = try r.env.clone(a);
                const assets = try std.fs.path.join(a, &.{ r.out, "assets" });
                if (cwd.access(r.io, assets, .{})) |_| try env.put("ASSETS", assets) else |_| _ = env.swapRemove("ASSETS");
                const res = try runEnv(a, r.io, argv.items, null, &env, 120) orelse return false;
                if (!res.ok) {
                    try say(r.io, "{s}boink dev: {s} link failed\n", .{ res.out, k.script });
                    return false;
                }
                try cwd.rename(try std.fs.path.join(a, &.{ dir, "stripped", "libboink_app.so" }), cwd, r.made, r.io);
            },
            .ios => {
                // `ios.sh` marks a copy of the archive for the simulator (`boink ios-retag`).
                cwd.deleteTree(r.io, r.made) catch {};
                const argv = try linkArgs(a, k.script, archive, r.made, r.env.get("URL_SCHEME") orelse "");
                var env = try r.env.clone(a);
                try env.put("BOINK_DEV_ASSETS", try std.fs.path.join(a, &.{ r.out, "assets" }));
                const res = try runEnv(a, r.io, argv, null, &env, 300) orelse return false;
                if (!res.ok) {
                    try say(r.io, "{s}boink dev: {s} link failed\n", .{ res.out, k.script });
                    return false;
                }
            },
        }
        return true;
    }

    /// A good build: the old app ends (its model saved), the new program goes to the device and
    /// starts. `error.DevStop` (with `code`) when the session cannot go on.
    pub fn reload(r: *Remote, n: u32) !void {
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        const a = arena.allocator();
        // A GPU app's APK has wgpu-native: the host again when the app gains or loses GpuDevice.
        if (r.kind == .android) {
            r.gpu = try r.usesGpu(a, r.archive);
            if (r.gpu != r.host_gpu) r.host_ready = false;
        }
        if (!r.host_ready) {
            if (try r.ensureHost(a)) |c| {
                r.code = c;
                return error.DevStop;
            }
            r.host_ready = true;
            r.host_gpu = r.gpu;
        }
        if (r.kind == .ios and r.starts == 0) try r.endOldApp(a);
        r.stopApp();
        r.launched = true;
        const ok = switch (r.kind) {
            .android => try r.startAndroid(a, n),
            .ios => try r.startIos(a, n),
        };
        if (!ok) {
            // The first start must work; later, the next good build tries again.
            if (r.starts == 0) {
                r.code = 1;
                return error.DevStop;
            }
            return;
        }
        r.starts += 1;
        r.running = n;
        try say(r.io, "boink dev: started build {d} on {s}\n", .{ n, r.serial });
    }

    fn startAndroid(r: *Remote, a: std.mem.Allocator, n: u32) !bool {
        try r.sendFiles(0);
        // The library, read-only, through a rename; no old `dev-specs`, no quit file.
        const pushed = try r.adb(a, &.{ "shell", "-T", try putCommand(a, "libboink_app.so", true) }, r.made, 120);
        if (pushed == null or !pushed.?.ok) {
            try say(r.io, "boink dev: cannot write the app's library on {s}: {s}\n", .{ r.serial, if (pushed) |p| std.mem.trim(u8, p.out, " \r\n") else "adb did not run" });
            return false;
        }
        const res = try r.adb(a, try startArgs(a, n), null, 60);
        const why: ?[]const u8 = if (res) |x| (startError(x.out) orelse if (x.ok) null else lastLine(x.out)) else "adb did not run";
        if (why) |w| {
            try say(r.io, "boink dev: the app did not start on {s} (am start: {s})\n", .{ r.serial, w });
            return false;
        }
        // The app's `[host] dev:` lines (logcat tag Boink) to this terminal.
        if (try r.pid(a)) |p| {
            r.child = std.process.spawn(r.io, .{
                .argv = &.{ r.tool, "-s", r.serial, "logcat", "-v", "brief", try std.fmt.allocPrint(a, "--pid={s}", .{p}), "Boink:I", "*:S" },
                .stdin = .ignore,
            }) catch null;
        }
        return true;
    }

    fn startIos(r: *Remote, a: std.mem.Allocator, n: u32) !bool {
        const inst = try r.simctl(a, &.{ "install", r.serial, r.made }, 300);
        if (inst == null or !inst.?.ok) {
            try say(r.io, "boink dev: simctl install failed on {s}: {s}\n", .{ r.serial, if (inst) |x| lastLine(x.out) else "xcrun did not run" });
            return false;
        }
        const cont = try r.simctl(a, &.{ "get_app_container", r.serial, ios_id, "data" }, 60);
        if (cont == null or !cont.?.ok) {
            try say(r.io, "boink dev: no data container of {s} on {s}\n", .{ ios_id, r.serial });
            return false;
        }
        try r.setStateDir(cont.?.out);
        const cwd = Io.Dir.cwd();
        try r.sendFiles(0);
        for ([_][]const u8{ "dev-specs", "dev-error", "dev-state.quit", "dev-assets", "dev-assets-taken" }) |f| cwd.deleteFile(r.io, try std.fs.path.join(a, &.{ r.state_dir, f })) catch |e| switch (e) {
            error.FileNotFound => {},
            else => return e,
        };
        var env = try r.env.clone(a);
        try env.put("SIMCTL_CHILD_BOINK_DEV_STATE", try std.fs.path.join(a, &.{ r.state_dir, "dev-state" }));
        try env.put("SIMCTL_CHILD_BOINK_DEV_BUILD", try std.fmt.allocPrint(a, "{d}", .{n}));
        const args = launchArgs(r.serial);
        const piped = builtin.os.tag != .windows;
        r.child = std.process.spawn(r.io, .{
            .argv = &.{ r.tool, "simctl", args[0], args[1], args[2], args[3], args[4] },
            .environ_map = &env,
            .stdin = .ignore,
            .stdout = if (piped) .pipe else .inherit,
            .stderr = if (piped) .pipe else .inherit,
            // Its own process group: a Ctrl-C in the terminal reaches boink only, which ends the app.
            .pgid = if (builtin.os.tag == .windows) null else 0,
        }) catch |e| {
            try say(r.io, "boink dev: the app did not start on {s} (simctl launch: {s})\n", .{ r.serial, @errorName(e) });
            return false;
        };
        if (piped) return try r.watchLaunch();
        return true;
    }

    /// `state_dir` in the data container `container` (the output of `get_app_container`), made.
    fn setStateDir(r: *Remote, container: []const u8) !void {
        r.state_dir = try std.fs.path.join(r.a, &.{ std.mem.trim(u8, container, " \r\n"), "Library", "boink-dev" });
        try Io.Dir.cwd().createDirPath(r.io, r.state_dir);
    }

    /// The app's process is in the simulator now.
    fn simAppRuns(r: *const Remote, a: std.mem.Allocator) !bool {
        const res = try r.simctl(a, &.{ "spawn", r.serial, "launchctl", "list" }, 30) orelse return false;
        return res.ok and simRuns(res.out);
    }

    /// iOS, before the first install of a session: an app that runs already ends on the quit
    /// file, so its model is saved (as on Android); 5 s at most, then `simctl terminate`.
    fn endOldApp(r: *Remote, a: std.mem.Allocator) !void {
        const cont = try r.simctl(a, &.{ "get_app_container", r.serial, ios_id, "data" }, 60) orelse return;
        // Not installed: nothing runs.
        if (!cont.ok or !try r.simAppRuns(a)) return;
        try r.setStateDir(cont.out);
        try r.put("dev-error", &.{""});
        try r.put("dev-state.quit", &.{""});
        const from = Io.Timestamp.now(r.io, .awake);
        while (from.untilNow(r.io, .awake).toMilliseconds() < 5000) {
            try r.io.sleep(.fromMilliseconds(100), .awake);
            if (!try r.simAppRuns(a)) {
                try say(r.io, "boink dev: the running app ended on the quit file\n", .{});
                return;
            }
        }
        try say(r.io, "boink dev: the running app did not end within 5 s: simctl terminate\n", .{});
        _ = try r.simctl(a, &.{ "terminate", r.serial, ios_id }, 30);
    }

    /// `simctl launch` stays while the app runs, and a failed one ends with a message and no app
    /// output. Wait (60 s at most) for the first output, the end, or (an app that says nothing)
    /// its process 2 s after the launch.
    fn watchLaunch(r: *Remote) !bool {
        const c = &r.child.?;
        const console = try r.a.create(Console);
        console.* = .{ .io = r.io, .out = c.stdout.?, .err = c.stderr.? };
        console.thread = try std.Thread.spawn(.{}, Console.run, .{console});
        // The thread closes the pipes: the child's kill must not.
        c.stdout = null;
        c.stderr = null;
        r.console = console;
        const id = c.id orelse return true;
        var k: u32 = 0;
        while (k < 1200 and !console.started.load(.seq_cst) and !devmod.interrupted()) : (k += 1) {
            if (reap(id)) {
                c.id = null;
                r.child = null;
                r.endConsole();
                if (console.started.load(.seq_cst)) return true;
                const why = lastLine(console.tail[0..console.tail_len]);
                try say(r.io, "boink dev: the app did not start on {s} (simctl launch: {s})\n", .{ r.serial, if (why.len == 0) "no output" else why });
                return false;
            }
            if (k >= 40 and k % 10 == 0) {
                var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
                defer arena.deinit();
                if (try r.simAppRuns(arena.allocator())) return true;
            }
            try r.io.sleep(.fromMilliseconds(50), .awake);
        }
        return true;
    }

    fn endConsole(r: *Remote) void {
        if (r.console) |c| c.end();
        r.console = null;
    }

    /// Once a session: the host is on the device. Null when it is, else the exit code.
    fn ensureHost(r: *Remote, a: std.mem.Allocator) !?u8 {
        if (r.kind == .ios) return null;
        const installed = if (try r.adb(a, &.{ "shell", "pm", "path", android_id }, null, 30)) |x| x.ok and std.mem.indexOf(u8, x.out, "package:") != null else false;
        if (r.no_host_build) {
            if (!installed) {
                try say(r.io, "boink dev: " ++ android_id ++ " is not on {s}: run once without --no-host-build\n", .{r.serial});
                return 2;
            }
            // A host APK made for a non-GPU app has no wgpu-native: the GPU calls would fail.
            if (r.gpu and !try r.apkHasGpu(a)) {
                try say(r.io, "boink dev: the host APK on {s} has no GPU library (the app uses core GpuDevice): run once without --no-host-build\n", .{r.serial});
                return 2;
            }
            return null;
        }
        const k = try r.kit(a) orelse return 2;
        const cwd = Io.Dir.cwd();
        // `URL_SCHEME` (apk.sh: the links that the app opens) is part of the host APK too.
        const scheme = if (r.kind == .android) r.env.get("URL_SCHEME") orelse "" else "";
        var hash = try platformHash(a, r.io, k, r.platform) +% if (scheme.len == 0) 0 else FileHash.hash(0, scheme);
        // wgpu-native and its license list are in a GPU app's APK, so they are part of the host.
        const wgpu = r.env.get("WGPU_DIR") orelse k.wgpu;
        if (r.gpu) {
            if (!try r.gpuHost(a)) return 1;
            hash +%= FileHash.hash(0, "gpu");
            hash +%= hashFile(a, r.io, try std.fs.path.join(a, &.{ wgpu, r.abi, "libwgpu_native.so" }));
            hash +%= hashFile(a, r.io, try std.fs.path.join(a, &.{ wgpu, "THIRD_PARTY_LICENSES.md" }));
        }
        const want = try std.fmt.allocPrint(a, "{x} {s} {s}\n", .{ hash, r.abi, r.serial });
        const stamp_path = try std.fs.path.join(a, &.{ r.out, "host.stamp" });
        const apk = try std.fs.path.join(a, &.{ r.out, "host", "outputs", "apk", "debug", "app-debug.apk" });
        const old = cwd.readFileAlloc(r.io, stamp_path, a, .limited(4096)) catch "";
        const have_apk = if (cwd.statFile(r.io, apk, .{})) |_| true else |_| false;
        if (installed and have_apk and std.mem.eql(u8, old, want)) return null;
        // The APK again only when the platform or the ABI changed (the stamp's first two words).
        const same_apk = have_apk and old.len > 0 and std.mem.startsWith(u8, old, want[0 .. std.mem.lastIndexOfScalar(u8, std.mem.trimEnd(u8, want, "\n"), ' ').? + 1]);
        if (!same_apk) {
            const jni = try std.fs.path.join(a, &.{ r.out, "jniLibs" });
            try cwd.createDirPath(r.io, try std.fs.path.join(a, &.{ jni, r.abi }));
            try cwd.copyFile(r.made, cwd, try std.fs.path.join(a, &.{ jni, r.abi, "libboink_app.so" }), r.io, .{});
            // Also for an app with no GpuDevice: it removes the library of an earlier build.
            var env = try r.env.clone(a);
            try env.put("WGPU_DIR", wgpu);
            try env.put("BOINK_DEV", "1");
            const lib = try runEnv(a, r.io, &.{ "sh", k.script, "gpu-lib", r.abi, r.archive, jni }, null, &env, 60);
            if (lib == null or !lib.?.ok) {
                try say(r.io, "{s}boink dev: {s} gpu-lib failed\n", .{ if (lib) |x| x.out else "", k.script });
                return 1;
            }
            try say(r.io, "boink dev: the host APK ({s} assemble, Gradle)\n", .{k.script});
            var child = std.process.spawn(r.io, .{ .argv = &.{ "sh", k.script, "assemble", jni, r.abi, try std.fs.path.join(a, &.{ r.out, "host" }) }, .stdout = .ignore }) catch |e| {
                try say(r.io, "boink dev: cannot run {s}: {s}\n", .{ k.script, @errorName(e) });
                return 1;
            };
            const term = try child.wait(r.io);
            if (!(term == .exited and term.exited == 0)) {
                try say(r.io, "boink dev: {s} assemble failed\n", .{k.script});
                return 1;
            }
        }
        // The install kills a running app: it ends first, on the quit file, so its model is saved.
        r.stopApp();
        try say(r.io, "boink dev: adb install -r (the host APK) on {s}\n", .{r.serial});
        const res = try r.adb(a, &.{ "install", "-r", apk }, null, 300);
        if (res == null or !res.?.ok or std.mem.indexOf(u8, res.?.out, "Success") == null) {
            try say(r.io, "boink dev: adb install failed on {s}: {s}\n", .{ r.serial, if (res) |x| lastLine(x.out) else "adb did not run" });
            return 1;
        }
        try cwd.writeFile(r.io, .{ .sub_path = stamp_path, .data = want });
        return null;
    }

    /// The pid of the app on the device, or null when it does not run.
    fn pid(r: *const Remote, a: std.mem.Allocator) !?[]const u8 {
        const res = try r.adb(a, &.{ "shell", "pidof", android_id }, null, 30) orelse return null;
        const p = std.mem.trim(u8, res.out, " \t\r\n");
        return if (res.ok and p.len > 0) p else null;
    }

    /// The app ends as on the desktop: an empty `dev-error`, the quit file, at most 5 s, then a
    /// forced stop. The log stream ends after the app.
    pub fn stopApp(r: *Remote) void {
        r.stopInner() catch |e| say(r.io, "boink dev: the stop on {s} failed: {s}\n", .{ r.serial, @errorName(e) }) catch {};
    }

    fn stopInner(r: *Remote) !void {
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const io = r.io;
        defer {
            if (r.child) |*c| {
                c.kill(io);
                r.child = null;
            }
            r.endConsole();
        }
        switch (r.kind) {
            .android => {
                const running = try r.pid(a) != null;
                _ = try r.adb(a, &.{ "shell", "-T", stopCommand(running) }, null, 30);
                if (!running) return;
                var k: u32 = 0;
                while (k < 100) : (k += 1) {
                    if (try r.pid(a) == null) {
                        if (r.running == 0) {
                            try say(io, "boink dev: the running app ended on the quit file\n", .{});
                        } else try say(io, "boink dev: build {d} ended on the quit file\n", .{r.running});
                        return;
                    }
                    try io.sleep(.fromMilliseconds(50), .awake);
                }
                try say(io, "boink dev: build {d} did not end within 5 s: am force-stop\n", .{r.running});
                _ = try r.adb(a, &.{ "shell", "am", "force-stop", android_id }, null, 30);
            },
            .ios => {
                if (r.state_dir.len == 0) return;
                try r.put("dev-error", &.{""});
                const c = if (r.child) |*c| c else return;
                const id = c.id orelse return;
                try r.put("dev-state.quit", &.{""});
                var k: u32 = 0;
                while (k < 100) : (k += 1) {
                    if (reap(id)) {
                        c.id = null;
                        // The app's last lines first.
                        r.endConsole();
                        try say(io, "boink dev: build {d} ended on the quit file\n", .{r.running});
                        return;
                    }
                    try io.sleep(.fromMilliseconds(50), .awake);
                }
                try say(io, "boink dev: build {d} did not end within 5 s: simctl terminate\n", .{r.running});
                _ = try r.simctl(a, &.{ "terminate", r.serial, ios_id }, 30);
            },
        }
    }

    /// `parts` into the dev file `name` on the device, through a temporary name and a rename.
    pub fn put(r: *Remote, name: []const u8, parts: []const []const u8) !void {
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const cwd = Io.Dir.cwd();
        switch (r.kind) {
            .android => {
                const local = try std.fs.path.join(a, &.{ r.out, "put.tmp" });
                try cwd.writeFile(r.io, .{ .sub_path = local, .data = try std.mem.concat(a, u8, parts) });
                const res = try r.adb(a, &.{ "shell", "-T", try putCommand(a, name, false) }, local, 60);
                if (res == null or !res.?.ok) try say(r.io, "boink dev: cannot write {s} on {s}\n", .{ name, r.serial });
            },
            .ios => {
                // Before the first start there is no container yet: the next start has the build.
                if (r.state_dir.len == 0) return;
                const path = try std.fs.path.join(a, &.{ r.state_dir, name });
                const tmp = try std.fmt.allocPrint(a, "{s}.tmp", .{path});
                try cwd.writeFile(r.io, .{ .sub_path = tmp, .data = try std.mem.concat(a, u8, parts) });
                try cwd.rename(tmp, cwd, path, r.io);
            },
        }
    }

    /// `boink ask`: the bytes of `dev-answer` for the ask `seq`, or null when none came. Other calls of adb can run
    /// at the same time.
    pub fn ask(r: *const Remote, a: std.mem.Allocator, seq: u32, line: []const u8, ms: i64) !?[]const u8 {
        switch (r.kind) {
            .android => {
                const local = try std.fs.path.join(a, &.{ r.out, "ask.tmp" });
                try Io.Dir.cwd().writeFile(r.io, .{ .sub_path = local, .data = try std.fmt.allocPrint(a, "ask {d} {s}\n", .{ seq, line }) });
                const res = try r.adb(a, &.{ "shell", "-T", try askCommand(a, ms) }, local, @divTrunc(ms, 1000) + 10) orelse return null;
                return if (res.ok) res.out else null;
            },
            .ios => {
                if (r.state_dir.len == 0) return null;
                return switch (try askm.askFolder(a, r.io, r.state_dir, seq, line, ms)) {
                    .good => |bytes| try std.fmt.allocPrint(a, "{d} ok\n{s}", .{ seq, bytes }),
                    .bad => |bytes| try std.fmt.allocPrint(a, "{d} error\n{s}", .{ seq, bytes }),
                };
            },
        }
    }

    /// The end of the session: the app ends.
    pub fn end(r: *Remote) void {
        if (r.launched) r.stopApp();
    }
};

/// One number for the host APK: the URL bundle's hash, or (a checkout) the contents of the
/// Gradle host, apk.sh and the archives of the ABI.
fn platformHash(a: std.mem.Allocator, io: Io, k: Remote.Kit, platform: []const u8) !u64 {
    if (stage.isUrl(platform)) return FileHash.hash(0, stage.urlHash(platform) orelse platform);
    var sum: u64 = 0;
    hashTree(a, io, k.dir, "host", &sum, 0);
    sum +%= hashFile(a, io, k.script);
    sum +%= hashFile(a, io, try std.fs.path.join(a, &.{ k.lib, "libboink_engine.a" }));
    sum +%= hashFile(a, io, try std.fs.path.join(a, &.{ k.lib, "libboink_jni.a" }));
    return sum;
}

fn hashFile(a: std.mem.Allocator, io: Io, path: []const u8) u64 {
    const data = Io.Dir.cwd().readFileAlloc(io, path, a, .limited(256 << 20)) catch return 0;
    defer a.free(data);
    var h = FileHash.init(0);
    h.update(path);
    h.update(data);
    return h.final();
}

/// The files below `dir/rel` (no dot entries, no `build`), their paths and contents, into `sum`.
fn hashTree(a: std.mem.Allocator, io: Io, dir: []const u8, rel: []const u8, sum: *u64, depth: u8) void {
    if (depth > 16) return;
    const path = std.fs.path.join(a, &.{ dir, rel }) catch return;
    var d = Io.Dir.cwd().openDir(io, path, .{ .iterate = true }) catch return;
    defer d.close(io);
    var it = d.iterate();
    while (it.next(io) catch null) |e| {
        if (e.name.len == 0 or e.name[0] == '.' or std.mem.eql(u8, e.name, "build")) continue;
        const sub = std.fs.path.join(a, &.{ rel, e.name }) catch return;
        switch (e.kind) {
            .directory => hashTree(a, io, dir, sub, sum, depth + 1),
            .file => sum.* +%= hashFile(a, io, std.fs.path.join(a, &.{ dir, sub }) catch return),
            else => {},
        }
    }
}

/// The child `id` has ended (and is reaped now).
fn reap(id: std.posix.pid_t) bool {
    // No simulator and no `waitpid` there.
    if (builtin.os.tag == .windows) return false;
    if (builtin.os.tag == .linux) {
        var st: i32 = 0;
        const rc: isize = @bitCast(std.os.linux.waitpid(id, &st, std.os.linux.W.NOHANG));
        return rc != 0;
    }
    var st: c_int = 0;
    return std.c.waitpid(id, &st, 1) != 0; // WNOHANG
}

/// `dev-assets`: its number, then the paths that changed.
fn message(a: std.mem.Allocator, seq: u32, new: []const []const u8, gone: []const []const u8) ![]const u8 {
    const all = try std.mem.concat(a, []const u8, &.{ new, gone });
    return std.fmt.allocPrint(a, "assets {d}\n{s}", .{ seq, try std.mem.join(a, "\n", all) });
}

fn lastLine(text: []const u8) []const u8 {
    const s = std.mem.trim(u8, text, " \t\r\n");
    const at = std.mem.lastIndexOfScalar(u8, s, '\n') orelse return s;
    return std.mem.trim(u8, s[at + 1 ..], " \t\r");
}

fn say(io: Io, comptime fmt: []const u8, args: anytype) !void {
    var buf: [4096]u8 = undefined;
    var w = @import("devserve.zig").terminal().writerStreaming(io, &buf);
    try w.interface.print(fmt, args);
    try w.interface.flush();
}

const t = std.testing;

test "pickAdb: the only device, --device, none, two, a device not ready" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const one = "List of devices attached\nemulator-5554\tdevice\n\n";
    try t.expectEqualStrings("emulator-5554", (try pickAdb(a, one, null)).ok);
    const two = "* daemon started successfully\nList of devices attached\nemulator-5554\tdevice\n38301FDJG007NB\tdevice\n";
    const many = try pickAdb(a, two, null);
    try t.expectEqual(@as(usize, 2), many.many.len);
    try t.expectEqualStrings("boink dev: 2 Android devices (emulator-5554, 38301FDJG007NB): give --device=SERIAL", try adbPickMessage(a, many, two));
    try t.expectEqualStrings("38301FDJG007NB", (try pickAdb(a, two, "38301FDJG007NB")).ok);
    try t.expectEqualStrings("boink dev: no Android device X (emulator-5554, 38301FDJG007NB)", try adbPickMessage(a, try pickAdb(a, two, "X"), two));
    const none = try pickAdb(a, "List of devices attached\n\n", null);
    try t.expect(none == .none);
    try t.expectEqualStrings("boink dev: no Android device or emulator (adb devices is empty): start an emulator (emulator -avd NAME) or connect a phone with USB debugging", try adbPickMessage(a, none, ""));
    const off = "List of devices attached\nemulator-5554\toffline\n";
    try t.expectEqualStrings("boink dev: emulator-5554 is offline (adb devices)", try adbPickMessage(a, try pickAdb(a, off, null), off));
    const un = "List of devices attached\nR5\tunauthorized\n";
    try t.expectEqualStrings("boink dev: R5 is unauthorized: accept the USB debugging prompt on the phone", try adbPickMessage(a, try pickAdb(a, un, null), un));
}

test "abiTarget: the Roc target of each ABI" {
    try t.expectEqualStrings("arm64glibc", abiTarget("arm64-v8a").?);
    try t.expectEqualStrings("x64glibc", abiTarget("x86_64").?);
    try t.expect(abiTarget("armeabi-v7a") == null);
    try t.expect(abiTarget("x86") == null);
}

test "putCommand, stopCommand, startArgs: the device commands" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try t.expectEqualStrings(
        "run-as dev.boink.host sh -c 'rm -f files/boink-dev/dev-specs files/boink-dev/dev-state.quit files/boink-dev/dev-assets files/boink-dev/dev-assets-taken && mkdir -p files/boink-dev && rm -f files/boink-dev/libboink_app.so.tmp && cat > files/boink-dev/libboink_app.so.tmp && chmod 0444 files/boink-dev/libboink_app.so.tmp && mv -f files/boink-dev/libboink_app.so.tmp files/boink-dev/libboink_app.so'",
        try putCommand(a, "libboink_app.so", true),
    );
    try t.expectEqualStrings(
        "run-as dev.boink.host sh -c 'mkdir -p files/boink-dev && rm -f files/boink-dev/dev-specs.tmp && cat > files/boink-dev/dev-specs.tmp && mv -f files/boink-dev/dev-specs.tmp files/boink-dev/dev-specs'",
        try putCommand(a, "dev-specs", false),
    );
    try t.expectEqualStrings("run-as dev.boink.host sh -c 'mkdir -p files/boink-dev && : > files/boink-dev/dev-error && : > files/boink-dev/dev-state.quit'", stopCommand(true));
    try t.expectEqualStrings("run-as dev.boink.host sh -c 'mkdir -p files/boink-dev && : > files/boink-dev/dev-error'", stopCommand(false));
    const s = try startArgs(a, 7);
    try t.expectEqualStrings("shell am start -W -n dev.boink.host/.MainActivity --es boink.dev.build 7", try std.mem.join(a, " ", s));
    try t.expectEqualStrings("Error type 3", startError("Starting: Intent\nError type 3\nError: Activity class does not exist.\n").?);
    try t.expect(startError("Starting: Intent\nStatus: ok\nLaunchState: COLD\n") == null);
}

test "filesCommand, readList: a tar of new files, and the list of the device" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const start = "run-as dev.boink.host sh -c '([ -d files/boink-dev ] || mkdir -p files/boink-dev) && cd files/boink-dev && : > files.list && ";
    try t.expectEqualStrings(start ++ "rm -rf dev-files && tar -xf - && mv -f files.list.new files.list'", try filesCommand(a, true, false, 0));
    // One pair of single quotes: the shell of the device gives the text to `run-as` as it is.
    const later = try filesCommand(a, false, true, 7);
    try t.expectEqual(@as(usize, 2), std.mem.count(u8, later, "'"));
    try t.expect(std.mem.startsWith(u8, later, start ++ "tar -xf - && (cd dev-files && xargs -0 rm -f < ../gone) && mv -f dev-assets.new dev-assets && mv -f files.list.new files.list && "));
    var files: FileSet = .empty;
    try files.put(a, "a b.pack", 0xfeed);
    try files.put(a, "deep/c.bc", 1);
    const read = try readList(a, try listText(a, &files));
    try t.expectEqual(@as(usize, 2), read.count());
    try t.expectEqual(@as(?u64, 0xfeed), read.get("a b.pack"));
    try t.expectEqual(@as(?u64, 1), read.get("deep/c.bc"));
    try t.expectEqual(@as(usize, 0), (try readList(a, "cut\r\nxyz path\n")).count());
}

test "launchArgs, stripCr: the simctl launch and the pty's line ends" {
    const line = try std.mem.join(t.allocator, " ", &launchArgs("U1"));
    defer t.allocator.free(line);
    try t.expectEqualStrings("launch --console-pty --terminate-running-process U1 dev.boink.host", line);
    var text = "a\r\nb\r\r\nc\n".*;
    try t.expectEqualStrings("a\nb\nc\n", stripCr(&text));
}

test "linkArgs, simRuns: the link with a URL scheme, the app in launchctl list" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try t.expectEqualStrings("bash ios.sh link sim a.a o.app --bundle-id dev.boink.host --name BoinkDev", try std.mem.join(a, " ", try linkArgs(a, "ios.sh", "a.a", "o.app", "")));
    try t.expectEqualStrings("bash ios.sh link sim a.a o.app --bundle-id dev.boink.host --name BoinkDev --scheme demo", try std.mem.join(a, " ", try linkArgs(a, "ios.sh", "a.a", "o.app", "demo")));
    try t.expect(simRuns("PID\tStatus\tLabel\n123\t0\tUIKitApplication:dev.boink.host[1a2b][rb-legacy]\n"));
    try t.expect(!simRuns("PID\tStatus\tLabel\n-\t0\tUIKitApplication:dev.boink.host[1a2b]\n"));
    try t.expect(!simRuns("9\t0\tUIKitApplication:dev.boink.hostx[1a2b]\n7\t0\tcom.apple.SpringBoard\n"));
}

test "pickSim, suggestSim: booted iOS simulators, the boot hint" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const booted =
        \\{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-18-2":[{"udid":"U1","name":"iPhone 16","state":"Booted"}],
        \\ "com.apple.CoreSimulator.SimRuntime.watchOS-11-2":[{"udid":"W1","name":"Apple Watch","state":"Booted"}]}}
    ;
    try t.expectEqualStrings("U1", (try pickSim(a, booted, null)).ok);
    try t.expectEqualStrings("U1", (try pickSim(a, booted, "iPhone 16")).ok);
    try t.expect((try pickSim(a, booted, "W1")) == .missing);
    const two =
        \\{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-18-2":[{"udid":"U1","name":"iPhone 16","state":"Booted"},{"udid":"U2","name":"iPhone 16 Pro","state":"Booted"}]}}
    ;
    try t.expectEqualStrings("boink dev: 2 booted iOS simulators (U1, U2): give --device=UDID", try simPickMessage(a, try pickSim(a, two, null), ""));
    const avail =
        \\{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-17-5":[{"udid":"A","name":"iPhone 15","state":"Shutdown","isAvailable":true}],
        \\ "com.apple.CoreSimulator.SimRuntime.iOS-18-2":[{"udid":"B","name":"iPad Air","state":"Shutdown","isAvailable":true},{"udid":"C","name":"iPhone 16","state":"Shutdown","isAvailable":true}],
        \\ "com.apple.CoreSimulator.SimRuntime.iOS-9-3":[{"udid":"D","name":"iPhone 6","state":"Shutdown","isAvailable":true}]}}
    ;
    const none = try pickSim(a, "{\"devices\":{}}", null);
    try t.expect(none == .none);
    try t.expectEqualStrings("boink dev: no booted iOS simulator: xcrun simctl boot \"iPhone 16\"", try simPickMessage(a, none, avail));
    try t.expectEqualStrings("boink dev: no booted iOS simulator: xcrun simctl boot NAME (xcrun simctl list devices available)", try simPickMessage(a, none, ""));
}

test "ensureHost --no-host-build: a GPU app needs wgpu-native in the host APK" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = t.io;
    const cwd = Io.Dir.cwd();
    const dir = ".zig-cache/devremote-gpu-test";
    cwd.deleteTree(io, dir) catch {};
    const out = try std.fs.path.join(a, &.{ dir, "out" });
    const apk_dir = try std.fs.path.join(a, &.{ out, "host", "outputs", "apk", "debug" });
    try cwd.createDirPath(io, apk_dir);
    const apk = try std.fs.path.join(a, &.{ apk_dir, "app-debug.apk" });
    var env: std.process.Environ.Map = .init(a);
    // /bin/echo stands in for adb: its output names the package, so the host counts as installed.
    var r: Remote = .{ .kind = .android, .io = io, .env = &env, .a = a, .tool = "/bin/echo", .serial = "package:dev.boink.host", .abi = "arm64-v8a", .out = out, .no_host_build = true, .gpu = true };
    try cwd.writeFile(io, .{ .sub_path = apk, .data = "PK\x03\x04lib/arm64-v8a/libboink_engine.so" });
    try t.expectEqual(@as(?u8, 2), try r.ensureHost(a));
    try cwd.writeFile(io, .{ .sub_path = apk, .data = "PK\x03\x04lib/arm64-v8a/libwgpu_native.so" });
    try t.expectEqual(@as(?u8, null), try r.ensureHost(a));
    try cwd.writeFile(io, .{ .sub_path = apk, .data = "PK\x03\x04lib/x86_64/libwgpu_native.so" });
    try t.expectEqual(@as(?u8, 2), try r.ensureHost(a));
    r.gpu = false;
    try t.expectEqual(@as(?u8, null), try r.ensureHost(a));
    cwd.deleteTree(io, dir) catch {};
}
