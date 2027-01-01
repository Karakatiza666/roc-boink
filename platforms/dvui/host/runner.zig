//! The app-facing test runner (docs/dvui/TESTING.md; docs/gpu/improve-C-effects-tooling.md
//! T1): `<app> --boink-test FILE... [--boink-seeds A..B] [--boink-golden FILE | --boink-update]
//! [--boink-report FILE.json] [--boink-timeout SEC] [-- app args]`.
//!
//! Each file is one script of the driver language (`script.zig`, `tasks.zig`). Its steps
//! choose the host: a `sim` line the simulation host, a `real` line the real host, a
//! window-only step (`screenshot`, `idle`, `close`, `focus`, `expect title`) the window
//! loop (`loop.zig`, only in the window build), and neither the headless engine.
//!
//! Every run is a child process (`fork`): a run starts from a fresh host, a crash or a hang
//! cannot take the runner with it, and each run has a wall-time limit (`--boink-timeout`,
//! default 120 s; the child is killed at the limit). The script driver itself has a step
//! limit and a turn limit. With `--boink-seeds A..B` a simulation script runs once per seed:
//! the first run's whole output (driver lines and task trace) is the reference, and the
//! other seeds must pass with the same driver lines (the trace lines, `  @...`, may differ:
//! same-time timers run in a seeded order, DESIGN.md R5). `--boink-golden FILE` compares the
//! reference output with FILE; `--boink-update` writes it (and the rect and style goldens of
//! `expect rects|styles`). `--boink-report` writes one JSON record per file, run and step.
//!
//! Exit code: 0 when every run of every file passed, 1 when one failed, 2 on a usage error.
const std = @import("std");
const os = @import("os.zig");
const sys = os.sys;
const roc = @import("roc.zig");
const script = @import("script.zig");
const tasks = @import("tasks.zig");
const jobs = @import("hostio").pool;

const gpa = std.heap.c_allocator;

pub const Opts = struct {
    files: []const []const u8,
    /// Inclusive seed range of `--boink-seeds`.
    seeds: ?[2]u64 = null,
    golden: ?[]const u8 = null,
    update: bool = false,
    report: ?[]const u8 = null,
    timeout_s: u64 = 120,
    /// After `--`: the window runner passes them to `init!` (headless scripts use `args`).
    app_args: []const []const u8 = &.{},
    /// `--boink-monkey SEED STEPS` (batch 3C): after each script, STEPS random events from
    /// SEED (`monkey` in script.zig). The same events in every run of `--boink-seeds` (the
    /// seeds vary the order of same-time timers; the driver lines must still agree);
    /// another SEED is another event sequence.
    monkey: ?[2]u64 = null,
};

const Mode = enum { engine, sim, real, window };

const Run = struct {
    seed: ?u64,
    out: []u8,
    code: u8,
    timed_out: bool,
    signal: u32,
    /// Steps differ from the reference run's (seeds).
    differs: ?[]u8 = null,
};

var stdout_buf: std.ArrayList(u8) = .empty;

/// Each run starts the host again in place of a fork (always on Windows; `BOINK_RUNNER_EXEC=1`).
var exec_runs = false;

fn say(comptime fmt: []const u8, args: anytype) void {
    stdout_buf.print(gpa, fmt, args) catch return;
    var rest = stdout_buf.items;
    while (rest.len > 0) {
        const n = sys.write(1, rest.ptr, rest.len);
        if (@as(isize, @bitCast(n)) <= 0) break;
        rest = rest[n..];
    }
    stdout_buf.clearRetainingCapacity();
}

fn readFile(path: []const u8) ?[]u8 {
    const z = gpa.dupeSentinel(u8, path, 0) catch return null;
    defer gpa.free(z);
    const rc = sys.open(z, .{ .ACCMODE = .RDONLY }, 0);
    if (@as(isize, @bitCast(rc)) < 0) return null;
    const fd: i32 = @intCast(rc);
    defer _ = sys.close(fd);
    return readAll(fd);
}

fn readAll(fd: i32) ?[]u8 {
    var buf: std.ArrayList(u8) = .empty;
    var chunk: [4096]u8 = undefined;
    while (true) {
        const n = sys.read(fd, &chunk, chunk.len);
        if (@as(isize, @bitCast(n)) < 0) {
            buf.deinit(gpa);
            return null;
        }
        if (n == 0) break;
        buf.appendSlice(gpa, chunk[0..n]) catch return null;
    }
    return buf.toOwnedSlice(gpa) catch null;
}

fn writeFile(path: []const u8, bytes: []const u8) bool {
    const z = gpa.dupeSentinel(u8, path, 0) catch return false;
    defer gpa.free(z);
    const rc = sys.open(z, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true }, 0o644);
    if (@as(isize, @bitCast(rc)) < 0) return false;
    const fd: i32 = @intCast(rc);
    defer _ = sys.close(fd);
    var rest = bytes;
    while (rest.len > 0) {
        const n = sys.write(fd, rest.ptr, rest.len);
        if (@as(isize, @bitCast(n)) <= 0) return false;
        rest = rest[n..];
    }
    return true;
}

/// The first word of each line decides the host (see the top of the file).
fn modeOf(src: []const u8) Mode {
    var mode: Mode = .engine;
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |raw| {
        var words = std.mem.tokenizeAny(u8, raw, " \t\r");
        const w0 = words.next() orelse continue;
        const eq = std.mem.eql;
        if (eq(u8, w0, "screenshot") or eq(u8, w0, "idle") or eq(u8, w0, "close") or eq(u8, w0, "focus")) return .window;
        if (eq(u8, w0, "expect")) if (words.next()) |w1| if (eq(u8, w1, "title")) return .window;
        if (eq(u8, w0, "sim")) mode = .sim;
        if (eq(u8, w0, "real")) mode = .real;
    }
    return mode;
}

/// The value of a first line `args "..."` (unescaped), if the script has one.
fn argsLine(path: []const u8) ?[]const u8 {
    const src = readFile(path) orelse return null;
    const line = std.mem.trim(u8, src[0 .. std.mem.indexOfScalar(u8, src, '\n') orelse src.len], " \t\r");
    if (!std.mem.startsWith(u8, line, "args ")) return null;
    const q = std.mem.trim(u8, line[5..], " \t");
    if (q.len < 2 or q[0] != '"') return null;
    var v: std.ArrayList(u8) = .empty;
    var i: usize = 1;
    while (i < q.len and q[i] != '"') : (i += 1) {
        if (q[i] == '\\' and i + 1 < q.len) {
            i += 1;
            v.append(gpa, switch (q[i]) {
                'n' => '\n',
                't' => '\t',
                else => q[i],
            }) catch return null;
        } else v.append(gpa, q[i]) catch return null;
    }
    return v.items;
}

/// The body of one run in its child process (the fork's child; on Windows the host started
/// again with `--boink-run-child`): its exit code.
fn childBody(path: []const u8, mode: Mode, seed: ?u64, monkey: ?[2]u64, app_args: []const []const u8) u8 {
    tasks.seed_override = seed;
    if (monkey) |m| script.monkey_after = m;
    return switch (mode) {
        .window => blk: {
            const root = @import("root");
            if (comptime @hasDecl(root, "has_window") and root.has_window) {
                var args: std.ArrayList([]const u8) = .empty;
                args.appendSlice(gpa, &.{ "--input", path }) catch break :blk 2;
                // The `args "..."` line first, then the arguments after `--`.
                if (argsLine(path)) |flags| args.append(gpa, flags) catch break :blk 2;
                args.appendSlice(gpa, app_args) catch break :blk 2;
                break :blk root.loop.run(args.items);
            }
            const msg = "FAIL line 0: (window)\n  this script has window steps (screenshot, idle, close, focus, expect title): run it with the window build (`zig build dvui-test -Ddvui ...`)\n";
            _ = sys.write(1, msg.ptr, msg.len);
            break :blk 1;
        },
        else => script.run(path),
    };
}

/// `--boink-run-child PATH MODE SEED MONKEY [-- app args]` (Windows: the run's child process,
/// started by `runChildExec`; SEED and MONKEY `-` when none, MONKEY `SEED,STEPS`).
pub fn childMain(args: []const []const u8) u8 {
    if (args.len < 4) return 2;
    const mode = std.meta.stringToEnum(Mode, args[1]) orelse return 2;
    const seed: ?u64 = if (std.mem.eql(u8, args[2], "-")) null else std.fmt.parseInt(u64, args[2], 10) catch return 2;
    var monkey: ?[2]u64 = null;
    if (!std.mem.eql(u8, args[3], "-")) {
        var it = std.mem.splitScalar(u8, args[3], ',');
        const a = std.fmt.parseInt(u64, it.next() orelse "", 10) catch return 2;
        const b = std.fmt.parseInt(u64, it.next() orelse "", 10) catch return 2;
        monkey = .{ a, b };
    }
    const app_args = if (args.len > 5 and std.mem.eql(u8, args[4], "--")) args[5..] else &.{};
    return childBody(args[0], mode, seed, monkey, app_args);
}

/// One run in a child process; its standard output is collected, standard error is
/// passed through. Killed after `timeout_s`.
fn runChild(path: []const u8, mode: Mode, seed: ?u64, o: Opts) Run {
    if (os.is_windows or exec_runs) return runChildExec(path, mode, seed, o);
    var fds: [2]i32 = undefined;
    if (sys.pipe2(&fds, .{ .CLOEXEC = true }) != 0) roc.guard.fatal("pipe failed");
    const pid_rc = sys.fork();
    if (@as(isize, @bitCast(pid_rc)) < 0) roc.guard.fatal("fork failed");
    if (pid_rc == 0) {
        // The child: standard output into the pipe, then the run.
        _ = sys.dup2(fds[1], 1);
        _ = sys.close(fds[0]);
        _ = sys.close(fds[1]);
        os.exitNow(childBody(path, mode, seed, o.monkey, o.app_args));
    }
    const pid: sys.pid_t = @intCast(pid_rc);
    _ = sys.close(fds[1]);
    var out: std.ArrayList(u8) = .empty;
    const deadline = roc.sched.now() + o.timeout_s * std.time.ns_per_s;
    var timed_out = false;
    var chunk: [8192]u8 = undefined;
    while (true) {
        const now = roc.sched.now();
        if (now >= deadline) {
            timed_out = true;
            _ = sys.kill(pid, .KILL);
            break;
        }
        var pfd = [_]sys.pollfd{.{ .fd = fds[0], .events = sys.POLL.IN, .revents = 0 }};
        const wait_ms: i32 = @intCast(@min((deadline - now) / std.time.ns_per_ms + 1, 1000));
        const prc = sys.poll(&pfd, 1, wait_ms);
        if (@as(isize, @bitCast(prc)) <= 0) continue;
        const n = sys.read(fds[0], &chunk, chunk.len);
        if (@as(isize, @bitCast(n)) < 0) continue;
        if (n == 0) break;
        out.appendSlice(gpa, chunk[0..n]) catch roc.guard.fatal("out of memory");
    }
    _ = sys.close(fds[0]);
    var st: i32 = 0;
    while (true) {
        const rc = sys.wait4(pid, &st, 0, null);
        if (@as(isize, @bitCast(rc)) >= 0 or sys.errno(rc) != .INTR) break;
    }
    const status: u32 = @bitCast(st);
    const exited = (status & 0x7f) == 0;
    const code: u8 = if (exited) @truncate(status >> 8) else 1;
    return .{
        .seed = seed,
        .out = out.toOwnedSlice(gpa) catch roc.guard.fatal("out of memory"),
        .code = code,
        .timed_out = timed_out,
        .signal = if (exited) 0 else status & 0x7f,
    };
}

/// Windows: no fork, so the host starts itself again (`--boink-run-child`) with its stdout
/// in a pipe (`jobs.Child`), and kills the child (its job) at the limit. Other systems run
/// this path with `BOINK_RUNNER_EXEC=1` (the test of the Windows runner on Linux).
fn runChildExec(path: []const u8, mode: Mode, seed: ?u64, o: Opts) Run {
    var ebuf: [4096]u8 = undefined;
    const exe = os.selfExe(&ebuf) orelse roc.guard.fatal("cannot find the host's executable");
    var sbuf: [24]u8 = undefined;
    var mbuf: [48]u8 = undefined;
    var argv: std.ArrayList([:0]u8) = .empty;
    defer {
        for (argv.items) |a| gpa.free(a);
        argv.deinit(gpa);
    }
    const fixed = [_][]const u8{
        exe,
        "--boink-run-child",
        path,
        @tagName(mode),
        if (seed) |sd| std.fmt.bufPrint(&sbuf, "{d}", .{sd}) catch "-" else "-",
        if (o.monkey) |m| std.fmt.bufPrint(&mbuf, "{d},{d}", .{ m[0], m[1] }) catch "-" else "-",
        "--",
    };
    for (fixed) |a| argv.append(gpa, gpa.dupeSentinel(u8, a, 0) catch roc.guard.fatal("out of memory")) catch roc.guard.fatal("out of memory");
    for (o.app_args) |a| argv.append(gpa, gpa.dupeSentinel(u8, a, 0) catch roc.guard.fatal("out of memory")) catch roc.guard.fatal("out of memory");
    var child = jobs.Child.start(gpa, argv.items, "", false) catch |e| {
        std.debug.print("[host] cannot start a test run ({s})\n", .{@errorName(e)});
        roc.guard.fatal("cannot start a test run");
    };
    defer child.closeAll();
    child.closeFd(&child.stdin);
    var out: std.ArrayList(u8) = .empty;
    const deadline = roc.sched.now() + o.timeout_s * std.time.ns_per_s;
    var timed_out = false;
    var chunk: [8192]u8 = undefined;
    while (child.stdout >= 0) {
        const now = roc.sched.now();
        if (now >= deadline) {
            timed_out = true;
            break;
        }
        var pfd = [_]sys.pollfd{.{ .fd = child.stdout, .events = sys.POLL.IN, .revents = 0 }};
        const wait_ms: i32 = @intCast(@min((deadline - now) / std.time.ns_per_ms + 1, 1000));
        if (sys.poll(&pfd, 1, wait_ms) == 0) continue;
        const n = sys.read(child.stdout, &chunk, chunk.len);
        if (sys.errno(n) == .AGAIN) continue;
        if (sys.errno(n) != .SUCCESS or n == 0) break;
        out.appendSlice(gpa, chunk[0..n]) catch roc.guard.fatal("out of memory");
    }
    if (timed_out) child.kill() else child.reap(true);
    return .{
        .seed = seed,
        .out = out.toOwnedSlice(gpa) catch roc.guard.fatal("out of memory"),
        .code = if (timed_out) 1 else @truncate(@as(u32, @bitCast(child.code))),
        .timed_out = timed_out,
        .signal = if (timed_out) 9 else 0,
    };
}

/// The driver lines of an output (without the task trace lines `  @...`).
fn steps(out: []const u8, into: *std.ArrayList(u8)) void {
    var lines = std.mem.splitScalar(u8, out, '\n');
    while (lines.next()) |l| {
        if (std.mem.startsWith(u8, l, "  @")) continue;
        into.appendSlice(gpa, l) catch roc.guard.fatal("out of memory");
        into.append(gpa, '\n') catch roc.guard.fatal("out of memory");
    }
}

/// "line N: want / got" of the first difference of two outputs.
fn firstDiff(want: []const u8, got: []const u8) []u8 {
    var a = std.mem.splitScalar(u8, want, '\n');
    var b = std.mem.splitScalar(u8, got, '\n');
    var line: usize = 1;
    while (true) : (line += 1) {
        const x = a.next();
        const y = b.next();
        if (x == null and y == null) return gpa.dupe(u8, "equal") catch roc.guard.fatal("out of memory");
        if (x == null or y == null or !std.mem.eql(u8, x.?, y.?))
            return std.fmt.allocPrint(gpa, "output line {d}:\n    want {s}\n    got  {s}", .{ line, x orelse "<end>", y orelse "<end>" }) catch roc.guard.fatal("out of memory");
    }
}

fn passed(r: Run) bool {
    return r.code == 0 and !r.timed_out and r.differs == null;
}

fn runFailure(r: Run, buf: *std.ArrayList(u8)) void {
    if (r.timed_out) buf.print(gpa, "timed out (killed)", .{}) catch {} else if (r.signal != 0) buf.print(gpa, "killed by signal {d}", .{r.signal}) catch {} else if (r.code != 0) buf.print(gpa, "exit code {d}", .{r.code}) catch {};
    if (r.differs) |d| buf.print(gpa, "{s}driver lines differ from the first seed's at {s}", .{ if (buf.items.len > 0) "; " else "", d }) catch {};
}

// ---------------------------------------------------------------- JSON report

fn jsonStr(o: *std.ArrayList(u8), s: []const u8) void {
    o.append(gpa, '"') catch return;
    for (s) |c| switch (c) {
        '"' => o.appendSlice(gpa, "\\\"") catch return,
        '\\' => o.appendSlice(gpa, "\\\\") catch return,
        '\n' => o.appendSlice(gpa, "\\n") catch return,
        '\t' => o.appendSlice(gpa, "\\t") catch return,
        '\r' => o.appendSlice(gpa, "\\r") catch return,
        0...8, 11, 12, 14...0x1f => o.print(gpa, "\\u{x:0>4}", .{c}) catch return,
        else => o.append(gpa, c) catch return,
    };
    o.append(gpa, '"') catch return;
}

/// The steps of a run's output: `ok N: TEXT` lines and the `FAIL line N: TEXT` record with
/// its indented message lines.
fn jsonSteps(o: *std.ArrayList(u8), out: []const u8) void {
    o.appendSlice(gpa, "[") catch return;
    var first = true;
    var lines = std.mem.splitScalar(u8, out, '\n');
    var pending_fail = false;
    var msg: std.ArrayList(u8) = .empty;
    defer msg.deinit(gpa);
    while (lines.next()) |l| {
        if (pending_fail) {
            if (std.mem.startsWith(u8, l, "  ") and !std.mem.startsWith(u8, l, "  @")) {
                if (msg.items.len > 0) msg.append(gpa, '\n') catch {};
                msg.appendSlice(gpa, l[2..]) catch {};
                continue;
            }
            o.appendSlice(gpa, ",\"message\":") catch {};
            jsonStr(o, msg.items);
            o.appendSlice(gpa, "}") catch {};
            pending_fail = false;
        }
        const ok = std.mem.startsWith(u8, l, "ok ");
        const fl = std.mem.startsWith(u8, l, "FAIL line ");
        if (!ok and !fl) continue;
        const rest = if (ok) l[3..] else l[10..];
        const colon = std.mem.indexOf(u8, rest, ": ") orelse continue;
        const num = std.fmt.parseInt(usize, rest[0..colon], 10) catch continue;
        if (!first) o.appendSlice(gpa, ",") catch {};
        first = false;
        o.print(gpa, "{{\"line\":{d},\"status\":\"{s}\",\"text\":", .{ num, if (ok) "ok" else "fail" }) catch {};
        jsonStr(o, rest[colon + 2 ..]);
        if (ok) o.appendSlice(gpa, "}") catch {} else {
            pending_fail = true;
            msg.clearRetainingCapacity();
        }
    }
    if (pending_fail) {
        o.appendSlice(gpa, ",\"message\":") catch {};
        jsonStr(o, msg.items);
        o.appendSlice(gpa, "}") catch {};
    }
    o.appendSlice(gpa, "]") catch {};
}

fn lastLine(out: []const u8) []const u8 {
    const t = std.mem.trimEnd(u8, out, "\n");
    const at = std.mem.lastIndexOfScalar(u8, t, '\n') orelse return t;
    return t[at + 1 ..];
}

// ---------------------------------------------------------------- the runner

pub fn run(o: Opts) u8 {
    if (std.c.getenv("BOINK_RUNNER_EXEC")) |v| exec_runs = std.mem.eql(u8, std.mem.span(v), "1");
    if (o.files.len == 0) {
        say("--boink-test needs at least one script file\n", .{});
        return 2;
    }
    if ((o.golden != null or o.update) and o.files.len != 1) {
        say("--boink-golden and --boink-update take one script file\n", .{});
        return 2;
    }
    if (o.update and o.golden == null) {
        say("--boink-update writes the file of --boink-golden: give both\n", .{});
        return 2;
    }
    var report: std.ArrayList(u8) = .empty;
    defer report.deinit(gpa);
    report.appendSlice(gpa, "{\"files\":[") catch {};
    var failed_files: usize = 0;
    var total_runs: usize = 0;
    for (o.files, 0..) |path, fi| {
        const src = readFile(path) orelse {
            say("FAIL {s}: cannot read it\n", .{path});
            return 2;
        };
        defer gpa.free(src);
        const mode = modeOf(src);
        var runs: std.ArrayList(Run) = .empty;
        defer {
            for (runs.items) |r| {
                gpa.free(r.out);
                if (r.differs) |d| gpa.free(d);
            }
            runs.deinit(gpa);
        }
        var ref_steps: std.ArrayList(u8) = .empty;
        defer ref_steps.deinit(gpa);
        const seeded = mode == .sim and o.seeds != null;
        const s0: u64 = if (seeded) o.seeds.?[0] else 0;
        const s1: u64 = if (seeded) o.seeds.?[1] else 0;
        say("[boink-test] {s} ({s}{s})\n", .{ path, @tagName(mode), if (seeded) ", seeds" else "" });
        var seed = s0;
        while (seed <= s1) : (seed += 1) {
            var r = runChild(path, mode, if (seeded) seed else null, o);
            total_runs += 1;
            if (runs.items.len == 0) {
                // The reference run: its whole output is shown.
                say("{s}", .{r.out});
                steps(r.out, &ref_steps);
            } else {
                var mine: std.ArrayList(u8) = .empty;
                defer mine.deinit(gpa);
                steps(r.out, &mine);
                if (!std.mem.eql(u8, mine.items, ref_steps.items)) r.differs = firstDiff(ref_steps.items, mine.items);
            }
            if (!passed(r) and runs.items.len > 0) {
                var why: std.ArrayList(u8) = .empty;
                defer why.deinit(gpa);
                runFailure(r, &why);
                say("[boink-test] seed {d}: {s} (replay: --boink-test {s} --boink-seeds {d})\n", .{ seed, why.items, path, seed });
                if (r.code != 0 or r.timed_out) {
                    // The failing run's own driver lines from its FAIL on.
                    if (std.mem.indexOf(u8, r.out, "FAIL line")) |at| say("{s}", .{r.out[at..]});
                }
            }
            runs.append(gpa, r) catch roc.guard.fatal("out of memory");
            if (s1 == std.math.maxInt(u64)) break;
        }
        // The golden (the first run's whole output).
        var golden: ?[]const u8 = null;
        var golden_ok = true;
        if (o.golden) |g| {
            const out0 = runs.items[0].out;
            if (o.update) {
                if (passed(runs.items[0]) and writeFile(g, out0)) {
                    golden = "written";
                    say("[boink-test] wrote {s}\n", .{g});
                } else {
                    golden = "not written";
                    golden_ok = false;
                    say("[boink-test] {s} not written (the run failed or the file cannot be written)\n", .{g});
                }
            } else if (readFile(g)) |want| {
                defer gpa.free(want);
                if (std.mem.eql(u8, want, out0)) golden = "equal" else {
                    golden = "differs";
                    golden_ok = false;
                    const d = firstDiff(want, out0);
                    defer gpa.free(d);
                    say("[boink-test] the output differs from the golden {s} at {s}\n", .{ g, d });
                }
            } else {
                golden = "missing";
                golden_ok = false;
                say("[boink-test] cannot read the golden {s} (--boink-update writes it)\n", .{g});
            }
        }
        var ok = golden_ok;
        for (runs.items) |r| ok = ok and passed(r);
        if (!ok) failed_files += 1;
        if (ok) {
            if (seeded) say("PASS {s}: seeds {d} to {d}, the same driver lines{s}\n", .{ path, s0, s1, if (golden != null) ", golden equal" else "" }) else say("PASS {s}{s}\n", .{ path, if (golden != null) ", golden equal" else "" });
        } else {
            var why: std.ArrayList(u8) = .empty;
            defer why.deinit(gpa);
            runFailure(runs.items[0], &why);
            say("FAIL {s}{s}{s}\n", .{ path, if (why.items.len > 0) ": " else "", why.items });
        }

        // The report record of this file.
        if (fi > 0) report.appendSlice(gpa, ",") catch {};
        report.appendSlice(gpa, "{\"file\":") catch {};
        jsonStr(&report, path);
        report.print(gpa, ",\"mode\":\"{s}\",\"status\":\"{s}\",\"golden\":", .{ @tagName(mode), if (ok) "pass" else "fail" }) catch {};
        if (golden) |g| jsonStr(&report, g) else report.appendSlice(gpa, "null") catch {};
        report.appendSlice(gpa, ",\"runs\":[") catch {};
        for (runs.items, 0..) |r, k| {
            if (k > 0) report.appendSlice(gpa, ",") catch {};
            report.appendSlice(gpa, "{\"seed\":") catch {};
            if (r.seed) |sd| report.print(gpa, "{d}", .{sd}) catch {} else report.appendSlice(gpa, "null") catch {};
            report.print(gpa, ",\"status\":\"{s}\",\"exit\":{d},\"timed_out\":{},\"signal\":{d},\"differs\":", .{ if (passed(r)) "pass" else "fail", r.code, r.timed_out, r.signal }) catch {};
            if (r.differs) |d| jsonStr(&report, d) else report.appendSlice(gpa, "null") catch {};
            report.appendSlice(gpa, ",\"summary\":") catch {};
            jsonStr(&report, lastLine(r.out));
            report.appendSlice(gpa, ",\"steps\":") catch {};
            // Steps of the first run, and of every failing one.
            if (k == 0 or !passed(r)) jsonSteps(&report, r.out) else report.appendSlice(gpa, "null") catch {};
            report.appendSlice(gpa, "}") catch {};
        }
        report.appendSlice(gpa, "]}") catch {};
    }
    report.print(gpa, "],\"passed\":{},\"files_failed\":{d},\"runs\":{d}}}\n", .{ failed_files == 0, failed_files, total_runs }) catch {};
    if (o.report) |rp| if (!writeFile(rp, report.items)) say("cannot write the report {s}\n", .{rp});
    if (o.files.len > 1) say("[boink-test] {d} file(s), {d} failed\n", .{ o.files.len, failed_files });
    return if (failed_files == 0) 0 else 1;
}
