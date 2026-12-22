//! The desktop host's entry (docs/gpu/DESIGN.md 6, 9.2). Links the app archive
//! (`roc build --target=x64glibc`, `inputs: [app], output: Archive`).
//!
//! Phase 5, smoke mode (`<app> --smoke [args...]`, no DVUI): `roc_init` with the
//! arguments after `--smoke` (joined by newlines), `roc_view`, then one line per
//! template op, `code n "a" "b"`, indented by tree depth. Every hole outside an
//! `each` item is called once with the init model: a text, attribute, show or
//! switch hole prints ` = "value"`, an `each` prints its keys, and a switch's
//! branch for that key prints below it. Then the static render (`roc_render`), and
//! the number of Roc allocations still live after the template and the model are
//! dropped (0, or the exit code is 1). `zig build dvui-smoke` compares the output
//! with `tests/dvui/smoke/<app>.ops`. Handlers and subscriptions are not called:
//! their hosted functions are stubs until phases 10 to 13 (`hosted.zig`).
//!
//! Phase 7, script mode (`<app> --script <file>`, no DVUI): the engine mounts the app
//! into the retained tree and a scripted event driver fires handlers by selector,
//! checking the render law after every event (`script.zig`).
//!
//! Phase 12, the headless real runner (`<app> --run [args...]`, no DVUI, no window):
//! the app is mounted into the retained tree and its tasks run on the real host (wall
//! clock, HTTP, stdin, stdout; `tasks.zig`, real mode) until `io.exit!(code)` or until
//! nothing can happen any more (no runnable task, no timer, no IO wait: a window would
//! wait for the user here, a headless run ends). Then R17: every task is canceled, the
//! loop runs up to 2 s, standard output and error are flushed, and the process exits
//! with the code (0 without `exit!`). Tool-mode apps (`lines.roc`, `stdio.roc`) are real
//! CLI programs this way. `BOINK_CHECK=1` adds the render law after every turn and an exit
//! check on standard error (`[host] exit check: ...`): 0 live Roc allocations (the
//! leak of abandoned tasks allowed), 0 tasks, 0 fiber stacks, one thread, the file
//! descriptors of the start; a failed check makes the exit code 70. `BOINK_TRACE=1`
//! prints the task trace on standard error.
//!
//! **The `--boink-*` flags** (docs/dvui/TESTING.md, improve-C T1): one namespace for the
//! platform's own flags, so an app's own arguments never collide with them; everything
//! after `--` goes to `init!` untouched. `--boink-help` lists them. `--boink-test FILE...` is
//! the test runner (`runner.zig`); `--boink-run` is `--run`; `--boink-check`, `--boink-trace`
//! are BOINK_CHECK=1 and BOINK_TRACE=1. The old spellings (`--smoke`, `--script FILE`,
//! `--run`, `--input FILE`, the BOINK_* environment variables) keep working.
//!
//! `zig build dvui-test-engine` compiles this file once into an object (`addObject`)
//! and links each app with `zig cc host.o app.a` (about 0.1 s instead of an 11 s host
//! compile per app).
const std = @import("std");
const os = @import("os.zig");
const sys = os.sys;
const roc = @import("roc.zig");
const abi = roc.abi;

comptime {
    _ = @import("hosted.zig");
}
const script = @import("script.zig");
const runner = @import("runner.zig");
const tasks = @import("tasks.zig");
const tree_mod = @import("tree.zig");
const engine_mod = @import("engine/engine.zig");

const Op = abi.__AnonStruct_abc85d7b07eebe63;
const CallArg = abi.__AnonStruct_67bc5834d04a4014;
const EnvList = abi.RocListWith(u64, false);
const gpa = std.heap.c_allocator;

var out: std.ArrayList(u8) = .empty;
var model: abi.RocBox = null;

fn print(comptime fmt: []const u8, args: anytype) void {
    out.print(gpa, fmt, args) catch roc.guard.fatal("out of memory");
}

/// A Roc string as a quoted literal: `"`, `\`, newline and tab escaped.
fn quoted(s: []const u8) void {
    print("\"", .{});
    for (s) |c| switch (c) {
        '"' => print("\\\"", .{}),
        '\\' => print("\\\\", .{}),
        '\n' => print("\\n", .{}),
        '\t' => print("\\t", .{}),
        else => print("{c}", .{c}),
    };
    print("\"", .{});
}

/// The argument of a hole call: the model (one more reference, consumed by the
/// callee), the empty env of the root block, no event data, the root block.
fn holeArg() CallArg {
    abi.increfBox(model, 1);
    return .{ .env = EnvList.empty(), .ev = abi.RocStr.empty(), .model = model, .block = 0 };
}

fn callText(f: roc.Callable) abi.RocStr {
    var arg = holeArg();
    var s: abi.RocStr = undefined;
    roc.callErased(f, &s, &arg);
    return s;
}

fn indent(depth: usize) void {
    for (0..depth) |_| print("  ", .{});
}

fn opLine(depth: usize, op: *const Op) void {
    indent(depth);
    print("{d} {d} ", .{ op.code, op.n });
    quoted(op.a.asSlice());
    print(" ", .{});
    quoted(op.b.asSlice());
}

/// Codes that call their `text` box: text hole, show, switch, each with a watched
/// hole, and the attribute holes (11 to 14).
fn hasText(code: u8) bool {
    return switch (code) {
        3, 5, 6, 9, 11, 12, 13, 14 => true,
        else => false,
    };
}

/// Print the node at `i` with its attributes and children; the index after it.
/// `item`: inside an `each` item, where holes read an env this run has not got.
fn node(ops: []const Op, i: usize, depth: usize, item: bool) usize {
    const op = &ops[i];
    opLine(depth, op);
    var value: ?abi.RocStr = null;
    if (!item and hasText(op.code)) {
        const v = callText(op.text);
        print(" = ", .{});
        quoted(v.asSlice());
        value = v;
    }
    print("\n", .{});
    var j = i + 1;
    switch (op.code) {
        1 => {
            while (j < ops.len and ops[j].code >= 10) : (j += 1) {
                opLine(depth + 1, &ops[j]);
                if (!item and hasText(ops[j].code)) {
                    const v = callText(ops[j].text);
                    print(" = ", .{});
                    quoted(v.asSlice());
                    v.decref(&roc.host);
                }
                print("\n", .{});
            }
            for (0..op.n) |_| {
                if (j >= ops.len) roc.guard.fatal("template ends inside an element");
                j = node(ops, j, depth + 1, item);
            }
        },
        4, 9 => {
            if (!item) {
                var arg = holeArg();
                var keys: abi.RocList(abi.RocStr) = undefined;
                roc.callErased(op.keys, &keys, &arg);
                indent(depth + 1);
                print("keys", .{});
                for (keys.items()) |k| {
                    print(" ", .{});
                    quoted(k.asSlice());
                }
                print("\n", .{});
                abi.decrefListOfStr(keys, &roc.host);
            }
            j = node(ops, j, depth + 1, true);
        },
        5, 7 => j = node(ops, j, depth + 1, item),
        6 => if (value) |key| {
            // The branch of this key: a template of its own.
            key.incref(1);
            var arg = key;
            var t: abi.Template = undefined;
            roc.callErased(op.branch, &t, &arg);
            template(t, depth + 1);
        },
        else => {},
    }
    if (value) |v| v.decref(&roc.host);
    return j;
}

/// Print a template's nodes, then drop it.
fn template(t: abi.Template, depth: usize) void {
    const ops = t.ops.items();
    var j: usize = 0;
    while (j < ops.len) j = node(ops, j, depth, false);
    t.decref(&roc.host);
}

fn writeAll(fd: i32, bytes: []const u8) void {
    var rest = bytes;
    while (rest.len > 0) {
        const n = sys.write(fd, rest.ptr, rest.len);
        if (@as(isize, @bitCast(n)) <= 0) return;
        rest = rest[n..];
    }
}

fn smoke(args: []const []const u8) u8 {
    const flags = std.mem.join(gpa, "\n", args) catch roc.guard.fatal("out of memory");
    defer gpa.free(flags);
    model = abi.roc_init(roc.str(flags));
    template(abi.roc_view(), 0);
    abi.increfBox(model, 1);
    const r = abi.roc_render(model);
    print("render ", .{});
    quoted(r.asSlice());
    print("\n", .{});
    r.decref(&roc.host);
    abi.roc_drop_model(model);
    model = null;
    print("live {d}\n", .{roc.live});
    writeAll(1, out.items);
    out.deinit(gpa);
    return if (roc.live == 0) 0 else 1;
}

/// Entries of a /proc directory (threads of `/proc/self/task`, fds of `/proc/self/fd`).
pub fn countDir(path: [*:0]const u8) usize {
    const rc = sys.open(path, .{ .ACCMODE = .RDONLY, .DIRECTORY = true }, 0);
    if (@as(isize, @bitCast(rc)) < 0) return 0;
    const fd: i32 = @intCast(rc);
    defer _ = sys.close(fd);
    var it: os.DirIter = .init(fd);
    var n: usize = 0;
    while (it.next()) |name| {
        if (!std.mem.eql(u8, name, ".") and !std.mem.eql(u8, name, "..")) n += 1;
    }
    // The directory's own fd is counted under /proc/self/fd.
    return n;
}

fn envOn(name: [*:0]const u8) bool {
    const v = std.c.getenv(name) orelse return false;
    const s = std.mem.span(v);
    return s.len > 0 and !std.mem.eql(u8, s, "0");
}

/// `--run`: the app on the real host, headless (see the top of the file).
fn runHeadless(args: []const []const u8) u8 {
    const check = envOn("BOINK_CHECK");
    const fds0 = countDir("/proc/self/fd");
    const flags = std.mem.join(gpa, "\n", args) catch roc.guard.fatal("out of memory");
    defer gpa.free(flags);
    const Tree = tree_mod.Tree;
    const E = engine_mod.Engine(Tree);
    var tree = Tree.init(gpa) catch roc.guard.fatal("out of memory");
    // Nothing takes the engine's report here: it prints new lines itself.
    E.print_reports = true;
    // DV3: `Router.load!` of an http(s) URL opens the system browser.
    @import("nav.zig").open_urls = true;
    E.start(&tree, flags);
    tasks.setCheckLaw(check);
    tasks.enableReal(&tree);
    while (tasks.exitCode() == null and !tasks.idle()) {
        tasks.realTurn(std.time.ns_per_s);
        // E8: tween plays on the wall clock (nothing is drawn; a leaving block goes when its
        // outro would have ended, at the next turn after it).
        tree.tweenTick(tasks.clockNs());
    }
    const clean = tasks.shutdown();
    const code = tasks.exitCode() orelse 0;
    const st = tasks.realStats();
    var failure: ?[]const u8 = null;
    if (tasks.takeFailure()) |m| {
        std.debug.print("[host] {s}\n", .{m});
        failure = "check failed";
    }
    E.deinit();
    tasks.deinit();
    @import("hosted.zig").dropStarted();
    const tree_live = tree.liveCount();
    tree.deinit();
    if (!check) return code;
    // Pool threads end shortly after their pool's deinit: wait up to 3 s for them.
    var threads = countDir("/proc/self/task");
    var waited: usize = 0;
    while (threads > 1 and waited < 300) : (waited += 1) {
        os.sleepNs(10 * std.time.ns_per_ms);
        threads = countDir("/proc/self/task");
    }
    const fds = countDir("/proc/self/fd");
    const live_ok = roc.live == 0 or st.abandoned > 0;
    std.debug.print("[host] exit check: code {d}, live {d}{s}, tasks {s}, tree nodes {d}, threads {d}, fds {d} (start {d}); {d} tasks started, {d} completions applied, {d} stale dropped, {d} misused\n", .{
        code,                                           roc.live,
        if (st.abandoned > 0) " (abandoned tasks leak)" else "", if (clean) "0" else "left",
        tree_live,                                      threads,
        fds,                                            fds0,
        st.started,                                     st.applied,
        st.stale,                                       st.misuse,
    });
    // Threads and fds are counted in /proc: Linux only.
    const proc_ok = !os.is_linux or (threads == 1 and fds == fds0);
    const ok = failure == null and live_ok and clean and tree_live == 0 and proc_ok and st.misuse == 0;
    if (!ok) {
        std.debug.print("[host] exit check FAILED\n", .{});
        return 70;
    }
    return code;
}

/// The platform's version and the Roc nightly it is built and tested with (the pin
/// check of scripts/ci.sh keeps ROC_NIGHTLY equal to .roc-version).
pub const VERSION = "0.0.1";
pub const ROC_NIGHTLY = "nightly-2026-12-16-0107675";

const help =
    \\usage: <app> [--boink-FLAG ...] [-- app arguments]
    \\
    \\  (no flag)                     the app in a window (the window build), arguments to init!
    \\  --boink-test FILE...            run test scripts; each file's steps choose the host:
    \\                                `sim` the simulation host, `real` the real host, window
    \\                                steps (screenshot, idle, close, focus, expect title) the
    \\                                window loop (window build), else the headless engine
    \\  --boink-seeds A..B | N          simulation scripts: every seed; the driver lines must agree
    \\  --boink-golden FILE             compare the first run's whole output with FILE
    \\  --boink-update                  write the --boink-golden FILE (and expect rects/styles goldens)
    \\  --boink-report FILE.json        one JSON record per file, run and step
    \\  --boink-timeout SEC             wall-time limit of each run (default 120)
    \\  --boink-monkey SEED STEPS       after each script, STEPS random events (checks after each)
    \\  --boink-run                     the app headless on the real host (tool mode), no window
    \\  --boink-check                   the render law after every turn and the exit check (BOINK_CHECK=1)
    \\  --boink-trace                   the task trace on standard error (BOINK_TRACE=1)
    \\  --boink-trace=FILE.json         the real host's task trace as Chrome trace events (Perfetto)
    \\  --boink-version                 the platform version and its Roc nightly
    \\  --boink-help                    this text
    \\  --                            everything after it goes to init! untouched
    \\
    \\Older spellings: --smoke [args], --script FILE, --run [args], --input FILE [args] (window).
    \\Environment: BOINK_SIM_SEED, BOINK_CHECK, BOINK_TRACE, BOINK_GOLDEN_WRITE, BOINK_CA_FILE,
    \\BOINK_VIDEO, BOINK_DECOR (app|server|libdecor|none), BOINK_LOG_DISPATCH, BOINK_LOG (0: no log file), BOINK_APP_NAME, BOINK_CHOOSER,
    \\BOINK_RUNNER_EXEC (1: each --boink-test run starts the app again, as on Windows, in place of a fork).
    \\Log file: $XDG_STATE_HOME/<app>/log (Windows: %LOCALAPPDATA%\<app>\Logs\log; crash-<ms>.txt next to it on a fatal error).
    \\Exit code of --boink-test: 0 all passed, 1 a failure, 2 usage.
    \\Script language: docs/dvui/TESTING.md.
    \\
;

fn usageError(comptime fmt: []const u8, args: anytype) u8 {
    var buf: [512]u8 = undefined;
    writeAll(2, std.fmt.bufPrint(&buf, fmt ++ " (--boink-help lists the flags)\n", args) catch "bad arguments\n");
    return 2;
}

/// `A..B` or `N`.
fn parseSeeds(s: []const u8) ?[2]u64 {
    if (std.mem.indexOf(u8, s, "..")) |at| {
        const a = std.fmt.parseInt(u64, s[0..at], 10) catch return null;
        const b = std.fmt.parseInt(u64, s[at + 2 ..], 10) catch return null;
        if (b < a or b - a > 10_000) return null;
        return .{ a, b };
    }
    const n = std.fmt.parseInt(u64, s, 10) catch return null;
    return .{ n, n };
}

/// The `--boink-*` command line.
fn runBoink(args: []const []const u8) u8 {
    var files: std.ArrayList([]const u8) = .empty;
    defer files.deinit(gpa);
    var app: std.ArrayList([]const u8) = .empty;
    defer app.deinit(gpa);
    var o: runner.Opts = .{ .files = &.{} };
    var testing = false;
    var run_mode = false;
    var i: usize = 0;
    const eq = std.mem.eql;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (eq(u8, a, "--")) {
            app.appendSlice(gpa, args[i + 1 ..]) catch return 2;
            break;
        }
        if (!std.mem.startsWith(u8, a, "--boink-")) {
            // A positional word: a script file after --boink-test, else an app argument.
            if (testing) files.append(gpa, a) catch return 2 else app.append(gpa, a) catch return 2;
            continue;
        }
        const flag = a["--boink-".len..];
        const value = struct {
            fn of(xs: []const []const u8, at: *usize, name: []const u8) ?[]const u8 {
                if (at.* + 1 >= xs.len) {
                    _ = usageError("--boink-{s} needs a value", .{name});
                    return null;
                }
                at.* += 1;
                return xs[at.*];
            }
        }.of;
        if (eq(u8, flag, "test")) {
            testing = true;
        } else if (eq(u8, flag, "seeds")) {
            const v = value(args, &i, flag) orelse return 2;
            o.seeds = parseSeeds(v) orelse return usageError("--boink-seeds: A..B or N, at most 10000 seeds, got {s}", .{v});
        } else if (eq(u8, flag, "golden")) {
            o.golden = value(args, &i, flag) orelse return 2;
        } else if (eq(u8, flag, "update")) {
            o.update = true;
            os.setEnv("BOINK_GOLDEN_WRITE", "1");
        } else if (eq(u8, flag, "report")) {
            o.report = value(args, &i, flag) orelse return 2;
        } else if (eq(u8, flag, "timeout")) {
            const v = value(args, &i, flag) orelse return 2;
            o.timeout_s = std.fmt.parseInt(u64, v, 10) catch return usageError("--boink-timeout: seconds, got {s}", .{v});
            if (o.timeout_s == 0) return usageError("--boink-timeout: at least 1 s", .{});
        } else if (eq(u8, flag, "monkey")) {
            // Batch 3C: random events after each script (script.zig `monkey`).
            const sv = value(args, &i, flag) orelse return 2;
            const nv = value(args, &i, flag) orelse return 2;
            const sd = std.fmt.parseInt(u64, sv, 10) catch return usageError("--boink-monkey SEED STEPS: SEED is a number, got {s}", .{sv});
            const st = std.fmt.parseInt(u64, nv, 10) catch return usageError("--boink-monkey SEED STEPS: STEPS is a number, got {s}", .{nv});
            if (st == 0 or st > 10_000) return usageError("--boink-monkey: 1 to 10000 steps", .{});
            o.monkey = .{ sd, st };
        } else if (eq(u8, flag, "run")) {
            run_mode = true;
        } else if (eq(u8, flag, "check")) {
            os.setEnv("BOINK_CHECK", "1");
        } else if (eq(u8, flag, "trace")) {
            os.setEnv("BOINK_TRACE", "1");
            tasks.trace_flag = true;
        } else if (std.mem.startsWith(u8, flag, "trace=")) {
            // Batch 3C: the real host's trace as Chrome trace events (Perfetto).
            if (flag.len == "trace=".len) return usageError("--boink-trace=FILE.json needs a file", .{});
            tasks.json_trace_path = flag["trace=".len..];
        } else if (eq(u8, flag, "help")) {
            writeAll(1, help);
            return 0;
        } else if (eq(u8, flag, "version")) {
            var buf: [256]u8 = undefined;
            writeAll(1, std.fmt.bufPrint(&buf, "boink-dvui {s}, Roc {s}\n", .{ VERSION, ROC_NIGHTLY }) catch "?\n");
            return 0;
        } else return usageError("unknown flag {s}", .{a});
    }
    if (testing and run_mode) return usageError("--boink-test and --boink-run are two modes: pick one", .{});
    if (testing) {
        // Tests write no log file (applog.zig).
        os.setEnv("BOINK_LOG", "0");
        o.files = files.items;
        o.app_args = app.items;
        return runner.run(o);
    }
    if (o.seeds != null or o.golden != null or o.update or o.report != null or o.monkey != null) return usageError("--boink-seeds, --boink-golden, --boink-update, --boink-report and --boink-monkey go with --boink-test", .{});
    if (run_mode) return runHeadless(app.items);
    return runWindow(app.items);
}

fn runWindow(args: []const []const u8) u8 {
    // Phase 14: the window host (`main_dvui.zig` on SDL3) runs the app in a window.
    const root = @import("root");
    if (comptime @hasDecl(root, "has_window") and root.has_window) return root.loop.run(args);
    writeAll(2, "usage: <app> --boink-test FILE... | --boink-run [-- args] | --boink-help   (a window: the dvui-run build)\n");
    return 2;
}

/// The command line after the program name.
pub fn run(args: []const []const u8) u8 {
    // One run of `--boink-test` started by the runner itself (no fork: Windows, BOINK_RUNNER_EXEC).
    if (args.len > 0 and std.mem.eql(u8, args[0], "--boink-run-child")) return runner.childMain(args[1..]);
    // The spec driver (docs/BOINK_SPECS.md 6.2, 6.4): only the spec hosts (`main_spec.zig`,
    // `main_walk_spec.zig`) have it.
    if (comptime @hasDecl(@import("root"), "spec_steps")) {
        if (args.len == 2 and std.mem.eql(u8, args[0], "--boink-spec")) {
            os.setEnv("BOINK_LOG", "0");
            return @import("specsteps.zig").run(args[1]);
        }
    }
    for (args) |a| {
        if (std.mem.eql(u8, a, "--")) break;
        if (std.mem.startsWith(u8, a, "--boink-")) return runBoink(args);
    }
    // Test modes write no log file (applog.zig).
    for (args) |a| if (std.mem.eql(u8, a, "--script") or std.mem.eql(u8, a, "--input")) {
        os.setEnv("BOINK_LOG", "0");
    };
    if (args.len > 0 and std.mem.eql(u8, args[0], "--smoke")) return smoke(args[1..]);
    if (args.len == 2 and std.mem.eql(u8, args[0], "--script")) return script.run(args[1]);
    if (args.len > 0 and std.mem.eql(u8, args[0], "--run")) return runHeadless(args[1..]);
    return runWindow(args);
}

pub fn main(init: std.process.Init.Minimal) !u8 {
    var args: std.ArrayList([]const u8) = .empty;
    defer args.deinit(gpa);
    if (os.is_windows) {
        // UTF-8 on the console (the console beside the window, and a terminal's).
        _ = os.kernel32.SetConsoleOutputCP(65001);
        _ = os.kernel32.SetConsoleCP(65001);
    }
    // Windows: the command line is UTF-16; the iterator converts each argument (kept until the exit).
    var it = if (os.is_windows) try init.args.iterateAllocator(gpa) else init.args.iterate();
    _ = it.next();
    while (it.next()) |a| try args.append(gpa, a);
    return run(args.items);
}

