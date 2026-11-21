//! shpc: the Shpadoinkle template compiler (docs/SHPC_DESIGN.md).
//!
//!   shpc build [--check] <dir or .shp>...   write Foo.roc and Foo.roc.map next to each Foo.shp
//!                                           (--check: fail on a stale file, write nothing)
//!   shpc emit <file.shp>                    print the generated Roc to stdout
//!   shpc check <app.roc> [roc]              roc check, with locations in generated files mapped to .shp

const std = @import("std");
const Io = std.Io;
const gen = @import("gen.zig");
const diagm = @import("diag.zig");

pub const lex = @import("lex.zig");
pub const parse = @import("parse.zig");

const usage =
    \\usage: shpc build [--check] <dir or .shp>...
    \\       shpc emit <file.shp>
    \\       shpc check <app.roc> [roc]
    \\
;

const Ctx = struct {
    a: std.mem.Allocator,
    io: Io,
    err: std.ArrayList(u8) = .empty,
};

pub fn main(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(a);
    var ctx: Ctx = .{ .a = a, .io = io };
    const code = run(&ctx, args) catch |e| blk: {
        try ctx.err.print(a, "shpc: {s}\n", .{@errorName(e)});
        break :blk 2;
    };
    if (ctx.err.items.len > 0) try Io.File.stderr().writeStreamingAll(io, ctx.err.items);
    return code;
}

fn run(ctx: *Ctx, args: []const [:0]const u8) !u8 {
    if (args.len < 2) {
        try ctx.err.appendSlice(ctx.a, usage);
        return 2;
    }
    const cmd = args[1];
    if (std.mem.eql(u8, cmd, "emit") and args.len == 3) {
        const r = try compileFile(ctx, args[2]) orelse return 1;
        try Io.File.stdout().writeStreamingAll(ctx.io, r.roc);
        return 0;
    }
    if (std.mem.eql(u8, cmd, "build")) {
        var check_only = false;
        var failed = false;
        var stale: u32 = 0;
        for (args[2..]) |p| {
            if (std.mem.eql(u8, p, "--check")) {
                check_only = true;
                continue;
            }
        }
        for (args[2..]) |p| {
            if (std.mem.eql(u8, p, "--check")) continue;
            var files: std.ArrayList([]const u8) = .empty;
            if (std.mem.endsWith(u8, p, ".shp")) {
                try files.append(ctx.a, p);
            } else {
                var dir = Io.Dir.cwd().openDir(ctx.io, p, .{ .iterate = true }) catch {
                    try ctx.err.print(ctx.a, "shpc: cannot open {s}\n", .{p});
                    return 2;
                };
                defer dir.close(ctx.io);
                var it = dir.iterate();
                while (try it.next(ctx.io)) |e| {
                    if (e.kind == .file or e.kind == .sym_link) if (std.mem.endsWith(u8, e.name, ".shp"))
                        try files.append(ctx.a, try std.fs.path.join(ctx.a, &.{ p, e.name }));
                }
                std.mem.sort([]const u8, files.items, {}, lessStr);
            }
            for (files.items) |f| {
                const r = try compileFile(ctx, f) orelse {
                    failed = true;
                    continue;
                };
                const base = f[0 .. f.len - 4];
                const roc_path = try std.fmt.allocPrint(ctx.a, "{s}.roc", .{base});
                const map_path = try std.fmt.allocPrint(ctx.a, "{s}.roc.map", .{base});
                const old = Io.Dir.cwd().readFileAlloc(ctx.io, roc_path, ctx.a, .limited(64 << 20)) catch null;
                const old_map = Io.Dir.cwd().readFileAlloc(ctx.io, map_path, ctx.a, .limited(64 << 20)) catch null;
                const fresh = old != null and std.mem.eql(u8, old.?, r.roc) and old_map != null and std.mem.eql(u8, old_map.?, r.map);
                if (fresh) continue;
                if (check_only) {
                    try ctx.err.print(ctx.a, "shpc: {s} is stale: run shpc build\n", .{roc_path});
                    stale += 1;
                    continue;
                }
                try Io.Dir.cwd().writeFile(ctx.io, .{ .sub_path = roc_path, .data = r.roc });
                try Io.Dir.cwd().writeFile(ctx.io, .{ .sub_path = map_path, .data = r.map });
                try gitignore(ctx, std.fs.path.dirname(f) orelse ".", std.fs.path.basename(base));
            }
        }
        if (failed) return 1;
        return if (stale > 0) 1 else 0;
    }
    if (std.mem.eql(u8, cmd, "check") and (args.len == 3 or args.len == 4)) {
        return check(ctx, args[2], if (args.len == 4) args[3] else "roc");
    }
    try ctx.err.appendSlice(ctx.a, usage);
    return 2;
}

fn lessStr(_: void, x: []const u8, y: []const u8) bool {
    return std.mem.lessThan(u8, x, y);
}

fn compileFile(ctx: *Ctx, path: []const u8) !?gen.Output {
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.a, .limited(16 << 20)) catch |e| {
        try ctx.err.print(ctx.a, "shpc: cannot read {s}: {s}\n", .{ path, @errorName(e) });
        return null;
    };
    const base = std.fs.path.basename(path);
    const module = base[0 .. base.len - 4];
    var d: diagm.Diag = .{ .gpa = ctx.a, .file = path, .src = src };
    if (module.len == 0 or !std.ascii.isUpper(module[0])) {
        try ctx.err.print(ctx.a, "shpc: {s}: the file name is the module name and must start with a capital letter\n", .{path});
        return null;
    }
    for (module) |c| if (!std.ascii.isAlphanumeric(c)) {
        try ctx.err.print(ctx.a, "shpc: {s}: the file name is the module name: letters and digits only\n", .{path});
        return null;
    };
    const r = gen.compile(ctx.a, src, .{ .file = base, .module = module }, &d) catch |e| switch (e) {
        error.Reported => {
            try ctx.err.appendSlice(ctx.a, d.out.items);
            return null;
        },
        else => return e,
    };
    if (d.out.items.len > 0) try ctx.err.appendSlice(ctx.a, d.out.items);
    return r;
}

const begin_mark = "# shpc: generated files (begin)";
const end_mark = "# shpc: generated files (end)";

/// Keep `Foo.roc` and `Foo.roc.map` in the marked block of `dir/.gitignore`.
fn gitignore(ctx: *Ctx, dir: []const u8, module: []const u8) !void {
    const path = try std.fs.path.join(ctx.a, &.{ dir, ".gitignore" });
    const old = Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.a, .limited(1 << 20)) catch "";
    var names: std.ArrayList([]const u8) = .empty;
    var before: []const u8 = old;
    var after: []const u8 = "";
    if (std.mem.indexOf(u8, old, begin_mark)) |b| {
        const e = std.mem.indexOfPos(u8, old, b, end_mark) orelse return;
        before = old[0..b];
        after = std.mem.trimStart(u8, old[e + end_mark.len ..], "\n");
        var it = std.mem.tokenizeScalar(u8, old[b + begin_mark.len .. e], '\n');
        while (it.next()) |l| try names.append(ctx.a, l);
    }
    const want = [_][]const u8{ try std.fmt.allocPrint(ctx.a, "{s}.roc", .{module}), try std.fmt.allocPrint(ctx.a, "{s}.roc.map", .{module}) };
    var changed = false;
    for (want) |w| {
        for (names.items) |n| {
            if (std.mem.eql(u8, n, w)) break;
        } else {
            try names.append(ctx.a, w);
            changed = true;
        }
    }
    if (!changed) return;
    std.mem.sort([]const u8, names.items, {}, lessStr);
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(ctx.a, before);
    if (before.len > 0 and before[before.len - 1] != '\n') try o.append(ctx.a, '\n');
    try o.print(ctx.a, "{s}\n", .{begin_mark});
    for (names.items) |n| try o.print(ctx.a, "{s}\n", .{n});
    try o.print(ctx.a, "{s}\n", .{end_mark});
    try o.appendSlice(ctx.a, after);
    try Io.Dir.cwd().writeFile(ctx.io, .{ .sub_path = path, .data = o.items });
}

// ---- shpc check (P9) ----

const MapLine = struct { gen_line: u32, gen_col: u32, src_line: u32, src_col: u32, len: u32 };

fn loadMap(ctx: *Ctx, roc_path: []const u8) !?[]MapLine {
    const map_path = try std.fmt.allocPrint(ctx.a, "{s}.map", .{roc_path});
    const text = Io.Dir.cwd().readFileAlloc(ctx.io, map_path, ctx.a, .limited(64 << 20)) catch return null;
    var out: std.ArrayList(MapLine) = .empty;
    var it = std.mem.tokenizeScalar(u8, text, '\n');
    while (it.next()) |l| {
        if (l.len == 0 or l[0] == '#') continue;
        var f = std.mem.tokenizeScalar(u8, l, ' ');
        var v: [5]u32 = undefined;
        for (&v) |*x| x.* = std.fmt.parseInt(u32, f.next() orelse return null, 10) catch return null;
        try out.append(ctx.a, .{ .gen_line = v[0], .gen_col = v[1], .src_line = v[2], .src_col = v[3], .len = v[4] });
    }
    return try out.toOwnedSlice(ctx.a);
}

fn lookup(m: []const MapLine, line: u32, col: u32) ?struct { line: u32, col: u32 } {
    for (m) |e| if (e.gen_line == line and col >= e.gen_col and col < e.gen_col + @max(e.len, 1))
        return .{ .line = e.src_line, .col = e.src_col + (col - e.gen_col) };
    return null;
}

/// Run `roc check app.roc`; after each report header that points into a
/// generated file, add the `.shp` location and line.
fn check(ctx: *Ctx, app: []const u8, roc: []const u8) !u8 {
    const res = try std.process.run(ctx.a, ctx.io, .{ .argv = &.{ roc, "check", app } });
    const text = try std.mem.concat(ctx.a, u8, &.{ res.stdout, res.stderr });
    const dir = std.fs.path.dirname(app) orelse ".";
    var o: std.ArrayList(u8) = .empty;
    var it = std.mem.splitScalar(u8, text, '\n');
    var first = true;
    while (it.next()) |line| {
        if (!first) try o.append(ctx.a, '\n');
        first = false;
        try o.appendSlice(ctx.a, line);
        // `── ● title ──── Foo.roc:12:3`
        const at = std.mem.lastIndexOf(u8, line, ".roc:") orelse continue;
        var s = at;
        while (s > 0 and line[s - 1] != ' ') s -= 1;
        const file = line[s .. at + 4];
        var nums = std.mem.tokenizeScalar(u8, line[at + 5 ..], ':');
        const l = std.fmt.parseInt(u32, nums.next() orelse continue, 10) catch continue;
        const c = std.fmt.parseInt(u32, std.mem.trimEnd(u8, nums.next() orelse continue, " "), 10) catch continue;
        const roc_path = if (std.fs.path.isAbsolute(file)) file else try std.fs.path.join(ctx.a, &.{ dir, std.fs.path.basename(file) });
        const m = try loadMap(ctx, roc_path) orelse continue;
        const shp_path = try std.fmt.allocPrint(ctx.a, "{s}.shp", .{roc_path[0 .. roc_path.len - 4]});
        const shp = Io.Dir.cwd().readFileAlloc(ctx.io, shp_path, ctx.a, .limited(16 << 20)) catch continue;
        if (lookup(m, l, c)) |p| {
            var ls: usize = 0;
            var k: u32 = 1;
            while (k < p.line) : (k += 1) ls = (std.mem.indexOfScalarPos(u8, shp, ls, '\n') orelse break) + 1;
            const le = std.mem.indexOfScalarPos(u8, shp, ls, '\n') orelse shp.len;
            try o.print(ctx.a, "\n  in {s}:{d}:{d}\n\n  {d} | {s}\n  ", .{ std.fs.path.basename(shp_path), p.line, p.col, p.line, shp[ls..le] });
            try o.appendNTimes(ctx.a, ' ', std.fmt.count("{d} | ", .{p.line}));
            for (shp[ls..@min(ls + p.col - 1, le)]) |ch| try o.append(ctx.a, if (ch == '\t') '\t' else ' ');
            try o.append(ctx.a, '^');
        } else {
            try o.print(ctx.a, "\n  in code that shpc wrote ({s}:{d}:{d}), not from {s}: an shpc bug, or an error a template caused there", .{ std.fs.path.basename(roc_path), l, c, std.fs.path.basename(shp_path) });
        }
    }
    try Io.File.stdout().writeStreamingAll(ctx.io, o.items);
    return switch (res.term) {
        .exited => |code| code,
        else => 1,
    };
}

test {
    _ = lex;
    _ = parse;
    _ = gen;
}
