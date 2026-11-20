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
//! dropped (0, or the exit code is 1). `zig build desktop-smoke` compares the output
//! with `tests/desktop/smoke/<app>.ops`. Handlers and subscriptions are not called:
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
//! CLI programs this way. `SHP_CHECK=1` adds the render law after every turn and an exit
//! check on standard error (`[host] exit check: ...`): 0 live Roc allocations (the
//! leak of abandoned tasks allowed), 0 tasks, 0 fiber stacks, one thread, the file
//! descriptors of the start; a failed check makes the exit code 70. `SHP_TRACE=1`
//! prints the task trace on standard error.
//!
//! **The `--shp-*` flags** (docs/desktop/TESTING.md, improve-C T1): one namespace for the
//! platform's own flags, so an app's own arguments never collide with them; everything
//! after `--` goes to `init!` untouched. `--shp-help` lists them. `--shp-test FILE...` is
//! the test runner (`runner.zig`); `--shp-run` is `--run`; `--shp-check`, `--shp-trace`
//! are SHP_CHECK=1 and SHP_TRACE=1. The old spellings (`--smoke`, `--script FILE`,
//! `--run`, `--input FILE`, the SHP_* environment variables) keep working.
//!
//! `zig build desktop-test-engine` compiles this file once into an object (`addObject`)
//! and links each app with `zig cc host.o app.a` (about 0.1 s instead of an 11 s host
//! compile per app).
const std = @import("std");
const linux = std.os.linux;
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
const CallArg = abi.__AnonStruct_68bb6c7b15edbf44;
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
        const n = linux.write(fd, rest.ptr, rest.len);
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
    const rc = linux.open(path, .{ .ACCMODE = .RDONLY, .DIRECTORY = true }, 0);
    if (@as(isize, @bitCast(rc)) < 0) return 0;
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    var buf: [8192]u8 align(8) = undefined;
    var n: usize = 0;
    while (true) {
        const got = linux.getdents64(fd, &buf, buf.len);
        if (@as(isize, @bitCast(got)) <= 0) break;
        var off: usize = 0;
        while (off < got) {
            const d: *align(1) linux.dirent64 = @ptrCast(&buf[off]);
            const name = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&buf[off + @offsetOf(linux.dirent64, "name")])), 0);
            if (!std.mem.eql(u8, name, ".") and !std.mem.eql(u8, name, "..")) n += 1;
            off += d.reclen;
        }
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
    const check = envOn("SHP_CHECK");
    const fds0 = countDir("/proc/self/fd");
    const flags = std.mem.join(gpa, "\n", args) catch roc.guard.fatal("out of memory");
    defer gpa.free(flags);
    const Tree = tree_mod.Tree;
    const E = engine_mod.Engine(Tree);
    var tree = Tree.init(gpa) catch roc.guard.fatal("out of memory");
    // Nothing takes the engine's report here: it prints new lines itself.
    E.print_reports = true;
    E.start(&tree, flags);
    tasks.setCheckLaw(check);
    tasks.enableReal(&tree);
    while (tasks.exitCode() == null and !tasks.idle()) tasks.realTurn(std.time.ns_per_s);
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
        const ts = linux.timespec{ .sec = 0, .nsec = 10 * std.time.ns_per_ms };
        _ = linux.nanosleep(&ts, null);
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
    const ok = failure == null and live_ok and clean and tree_live == 0 and threads == 1 and fds == fds0 and st.misuse == 0;
    if (!ok) {
        std.debug.print("[host] exit check FAILED\n", .{});
        return 70;
    }
    return code;
}

/// The platform's version and the Roc nightly it is built and tested with (the pin
/// check of scripts/ci.sh keeps ROC_NIGHTLY equal to .roc-version).
pub const VERSION = "0.0.1-dev";
pub const ROC_NIGHTLY = "nightly-2026-11-15-f25da45";

const help =
    \\usage: <app> [--shp-FLAG ...] [-- app arguments]
    \\
    \\  (no flag)                     the app in a window (the window build), arguments to init!
    \\  --shp-test FILE...            run test scripts; each file's steps choose the host:
    \\                                `sim` the simulation host, `real` the real host, window
    \\                                steps (screenshot, idle, close, focus, expect title) the
    \\                                window loop (window build), else the headless engine
    \\  --shp-seeds A..B | N          simulation scripts: every seed; the driver lines must agree
    \\  --shp-golden FILE             compare the first run's whole output with FILE
    \\  --shp-update                  write the --shp-golden FILE (and expect rects/styles goldens)
    \\  --shp-report FILE.json        one JSON record per file, run and step
    \\  --shp-timeout SEC             wall-time limit of each run (default 120)
    \\  --shp-monkey SEED STEPS       after each script, STEPS random events (checks after each)
    \\  --shp-run                     the app headless on the real host (tool mode), no window
    \\  --shp-check                   the render law after every turn and the exit check (SHP_CHECK=1)
    \\  --shp-trace                   the task trace on standard error (SHP_TRACE=1)
    \\  --shp-trace=FILE.json         the real host's task trace as Chrome trace events (Perfetto)
    \\  --shp-version                 the platform version and its Roc nightly
    \\  --shp-help                    this text
    \\  --                            everything after it goes to init! untouched
    \\
    \\Older spellings: --smoke [args], --script FILE, --run [args], --input FILE [args] (window).
    \\Environment: SHP_SIM_SEED, SHP_CHECK, SHP_TRACE, SHP_GOLDEN_WRITE, SHP_CA_FILE,
    \\SHP_VIDEO, SHP_DECOR (app|server|libdecor|none), SHP_LOG_DISPATCH, SHP_LOG (0: no log file), SHP_APP_NAME, SHP_CHOOSER.
    \\Log file: $XDG_STATE_HOME/<app>/log (crash-<ms>.txt next to it on a fatal error).
    \\Exit code of --shp-test: 0 all passed, 1 a failure, 2 usage.
    \\Script language: docs/desktop/TESTING.md.
    \\
;

extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;

fn usageError(comptime fmt: []const u8, args: anytype) u8 {
    var buf: [512]u8 = undefined;
    writeAll(2, std.fmt.bufPrint(&buf, fmt ++ " (--shp-help lists the flags)\n", args) catch "bad arguments\n");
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

/// The `--shp-*` command line.
fn runShp(args: []const []const u8) u8 {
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
        if (!std.mem.startsWith(u8, a, "--shp-")) {
            // A positional word: a script file after --shp-test, else an app argument.
            if (testing) files.append(gpa, a) catch return 2 else app.append(gpa, a) catch return 2;
            continue;
        }
        const flag = a["--shp-".len..];
        const value = struct {
            fn of(xs: []const []const u8, at: *usize, name: []const u8) ?[]const u8 {
                if (at.* + 1 >= xs.len) {
                    _ = usageError("--shp-{s} needs a value", .{name});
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
            o.seeds = parseSeeds(v) orelse return usageError("--shp-seeds: A..B or N, at most 10000 seeds, got {s}", .{v});
        } else if (eq(u8, flag, "golden")) {
            o.golden = value(args, &i, flag) orelse return 2;
        } else if (eq(u8, flag, "update")) {
            o.update = true;
            _ = setenv("SHP_GOLDEN_WRITE", "1", 1);
        } else if (eq(u8, flag, "report")) {
            o.report = value(args, &i, flag) orelse return 2;
        } else if (eq(u8, flag, "timeout")) {
            const v = value(args, &i, flag) orelse return 2;
            o.timeout_s = std.fmt.parseInt(u64, v, 10) catch return usageError("--shp-timeout: seconds, got {s}", .{v});
            if (o.timeout_s == 0) return usageError("--shp-timeout: at least 1 s", .{});
        } else if (eq(u8, flag, "monkey")) {
            // Batch 3C: random events after each script (script.zig `monkey`).
            const sv = value(args, &i, flag) orelse return 2;
            const nv = value(args, &i, flag) orelse return 2;
            const sd = std.fmt.parseInt(u64, sv, 10) catch return usageError("--shp-monkey SEED STEPS: SEED is a number, got {s}", .{sv});
            const st = std.fmt.parseInt(u64, nv, 10) catch return usageError("--shp-monkey SEED STEPS: STEPS is a number, got {s}", .{nv});
            if (st == 0 or st > 10_000) return usageError("--shp-monkey: 1 to 10000 steps", .{});
            o.monkey = .{ sd, st };
        } else if (eq(u8, flag, "run")) {
            run_mode = true;
        } else if (eq(u8, flag, "check")) {
            _ = setenv("SHP_CHECK", "1", 1);
        } else if (eq(u8, flag, "trace")) {
            _ = setenv("SHP_TRACE", "1", 1);
            tasks.trace_flag = true;
        } else if (std.mem.startsWith(u8, flag, "trace=")) {
            // Batch 3C: the real host's trace as Chrome trace events (Perfetto).
            if (flag.len == "trace=".len) return usageError("--shp-trace=FILE.json needs a file", .{});
            tasks.json_trace_path = flag["trace=".len..];
        } else if (eq(u8, flag, "help")) {
            writeAll(1, help);
            return 0;
        } else if (eq(u8, flag, "version")) {
            var buf: [256]u8 = undefined;
            writeAll(1, std.fmt.bufPrint(&buf, "shpadoinkle-desktop {s}, Roc {s}\n", .{ VERSION, ROC_NIGHTLY }) catch "?\n");
            return 0;
        } else return usageError("unknown flag {s}", .{a});
    }
    if (testing and run_mode) return usageError("--shp-test and --shp-run are two modes: pick one", .{});
    if (testing) {
        // Tests write no log file (applog.zig).
        _ = setenv("SHP_LOG", "0", 1);
        o.files = files.items;
        o.app_args = app.items;
        return runner.run(o);
    }
    if (o.seeds != null or o.golden != null or o.update or o.report != null or o.monkey != null) return usageError("--shp-seeds, --shp-golden, --shp-update, --shp-report and --shp-monkey go with --shp-test", .{});
    if (run_mode) return runHeadless(app.items);
    return runWindow(app.items);
}

fn runWindow(args: []const []const u8) u8 {
    // Phase 14: the window host (`main_dvui.zig` on SDL3) runs the app in a window.
    const root = @import("root");
    if (comptime @hasDecl(root, "has_window") and root.has_window) return root.loop.run(args);
    writeAll(2, "usage: <app> --shp-test FILE... | --shp-run [-- args] | --shp-help   (a window: the desktop-run build)\n");
    return 2;
}

/// The command line after the program name.
pub fn run(args: []const []const u8) u8 {
    for (args) |a| {
        if (std.mem.eql(u8, a, "--")) break;
        if (std.mem.startsWith(u8, a, "--shp-")) return runShp(args);
    }
    // Test modes write no log file (applog.zig).
    for (args) |a| if (std.mem.eql(u8, a, "--script") or std.mem.eql(u8, a, "--input")) {
        _ = setenv("SHP_LOG", "0", 1);
    };
    if (args.len > 0 and std.mem.eql(u8, args[0], "--smoke")) return smoke(args[1..]);
    if (args.len == 2 and std.mem.eql(u8, args[0], "--script")) return script.run(args[1]);
    if (args.len > 0 and std.mem.eql(u8, args[0], "--run")) return runHeadless(args[1..]);
    return runWindow(args);
}

pub fn main(init: std.process.Init.Minimal) !u8 {
    var args: std.ArrayList([]const u8) = .empty;
    defer args.deinit(gpa);
    var it = init.args.iterate();
    _ = it.next();
    while (it.next()) |a| try args.append(gpa, a);
    return run(args.items);
}

