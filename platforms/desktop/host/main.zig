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

/// The command line after the program name.
pub fn run(args: []const []const u8) u8 {
    if (args.len > 0 and std.mem.eql(u8, args[0], "--smoke")) return smoke(args[1..]);
    if (args.len == 2 and std.mem.eql(u8, args[0], "--script")) return script.run(args[1]);
    writeAll(2, "usage: <app> --smoke [args...] | --script <file>   (the window loop is a later phase)\n");
    return 2;
}

pub fn main(init: std.process.Init.Minimal) !u8 {
    var args: std.ArrayList([]const u8) = .empty;
    defer args.deinit(gpa);
    var it = init.args.iterate();
    _ = it.next();
    while (it.next()) |a| try args.append(gpa, a);
    return run(args.items);
}

