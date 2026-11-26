//! L0 (a) probe: the Model path tree of an L3 app from boink's own script scan
//! (parse.scanScript, parse.recordFields). Not part of boink: a sketch of what L1
//! adds. Usage: tree <app.roc> [Model]
//!
//! Prints one line per path: `path : type text`. `[]` is a list item. A leaf
//! that the scan cannot open says why in `<...>`.
const std = @import("std");
const Io = std.Io;
const parse = @import("parse");

const Module = struct {
    dir: []const u8,
    aliases: []const parse.Alias,
    imports: []const []const u8,
    header: []const u8, // the app header text (packages), or ""
};

const Ctx = struct {
    a: std.mem.Allocator,
    io: Io,
    out: std.ArrayList(u8) = .empty,
    cache: std.StringHashMapUnmanaged(*Module) = .empty,

    fn load(c: *Ctx, path: []const u8, header_from: []const u8) ?*Module {
        if (c.cache.get(path)) |m| return m;
        const src = Io.Dir.cwd().readFileAlloc(c.io, path, c.a, .limited(16 << 20)) catch return null;
        const info = parse.scanScript(c.a, src, .{ .start = 0, .end = @intCast(src.len) }) catch return null;
        var aliases: std.ArrayList(parse.Alias) = .empty;
        aliases.appendSlice(c.a, info.aliases) catch return null;
        // Extension 1: the aliases in a type module's block (`Auth :: [].{` then
        // one tab, `State : {...}`), which the column-0 scan does not read.
        nested(c.a, src, &aliases) catch return null;
        var imports: std.ArrayList([]const u8) = .empty;
        var it = std.mem.splitScalar(u8, src, '\n');
        while (it.next()) |ln| if (std.mem.startsWith(u8, ln, "import ")) imports.append(c.a, std.mem.trimEnd(u8, ln, " \t\r")) catch return null;
        const m = c.a.create(Module) catch return null;
        const header = if (std.mem.startsWith(u8, src, "app ")) src[0 .. std.mem.indexOf(u8, src, "\n}") orelse 0] else header_from;
        m.* = .{ .dir = std.fs.path.dirname(path) orelse ".", .aliases = aliases.items, .imports = imports.items, .header = header };
        c.cache.put(c.a, path, m) catch return null;
        return m;
    }

    /// The file of module `Mod` (`Auth`, or `core.Lens` by an import) seen from `m`.
    fn moduleFile(c: *Ctx, m: *Module, name: []const u8) ?[]const u8 {
        for (m.imports) |imp| {
            var rest = imp["import ".len..];
            if (std.mem.indexOf(u8, rest, " exposing")) |e| rest = rest[0..e];
            var alias_name: []const u8 = rest;
            if (std.mem.indexOf(u8, rest, " as ")) |e| {
                alias_name = rest[e + 4 ..];
                rest = rest[0..e];
            } else if (std.mem.lastIndexOfScalar(u8, rest, '.')) |d| alias_name = rest[d + 1 ..];
            if (!std.mem.eql(u8, std.mem.trim(u8, alias_name, " "), name)) continue;
            if (std.mem.indexOfScalar(u8, rest, '.')) |d| {
                // `pkg.Mod`: the package's main.roc from the app header.
                const pkg = rest[0..d];
                const key = std.fmt.allocPrint(c.a, "{s}: \"", .{pkg}) catch return null;
                const at = std.mem.indexOf(u8, m.header, key) orelse return null;
                const q0 = at + key.len;
                const q1 = std.mem.indexOfScalarPos(u8, m.header, q0, '"') orelse return null;
                const main_roc = m.header[q0..q1];
                const pdir = std.fs.path.dirname(main_roc) orelse ".";
                return std.fmt.allocPrint(c.a, "{s}/{s}/{s}.roc", .{ m.dir, pdir, rest[d + 1 ..] }) catch null;
            }
            return std.fmt.allocPrint(c.a, "{s}/{s}.roc", .{ m.dir, rest }) catch null;
        }
        return null;
    }

    fn line(c: *Ctx, path: []const u8, ty: []const u8, note: []const u8) !void {
        try c.out.print(c.a, "{s} : {s}{s}\n", .{ if (path.len == 0) "." else path, ty, note });
    }

    fn walk(c: *Ctx, m: *Module, ty_in: []const u8, path: []const u8, depth: u32) !void {
        var ty = std.mem.trim(u8, ty_in, " \t\r\n");
        // Extension 2: a default (`x : U16 ?? 8080`): the type is before `??`.
        if (ty.len > 0 and ty[0] != '{') {
            if (std.mem.indexOf(u8, ty, " ??")) |e| ty = std.mem.trim(u8, ty[0..e], " ");
        }
        if (depth > 16) return c.line(path, ty, "  <too deep>");
        if (ty.len > 0 and ty[0] == '{') {
            const fs = (try parse.recordFields(c.a, ty)) orelse return c.line(path, ty, "  <bad record>");
            if (path.len > 0) try c.line(path, "{...}", "");
            for (fs) |f| {
                var name = f.name;
                var opt: []const u8 = "";
                // Extension 3: an optional field `x ?: T` (recordFields gives the name `x ?`).
                if (std.mem.endsWith(u8, name, "?")) {
                    name = std.mem.trim(u8, name[0 .. name.len - 1], " ");
                    opt = "?";
                }
                if (std.mem.startsWith(u8, name, "..")) {
                    try c.line(try std.fmt.allocPrint(c.a, "{s}{s}", .{ path, name }), "<open record>", "");
                    continue;
                }
                const p = if (path.len == 0) try std.fmt.allocPrint(c.a, "{s}{s}", .{ name, opt }) else try std.fmt.allocPrint(c.a, "{s}.{s}{s}", .{ path, name, opt });
                try c.walk(m, f.ty, p, depth + 1);
            }
            return;
        }
        if (std.mem.startsWith(u8, ty, "List(") and ty[ty.len - 1] == ')') {
            try c.line(path, ty, "");
            return c.walk(m, ty[5 .. ty.len - 1], try std.fmt.allocPrint(c.a, "{s}[]", .{path}), depth + 1);
        }
        if (ty.len > 0 and ty[0] == '[') return c.line(path, ty, "  <tags: leaf>");
        if (ty.len > 0 and (ty[0] == '(' or std.ascii.isLower(ty[0]))) return c.line(path, ty, "  <tuple or type variable: leaf>");
        const builtins = [_][]const u8{ "Str", "Bool", "U8", "U16", "U32", "U64", "U128", "I8", "I16", "I32", "I64", "I128", "F32", "F64", "Dec" };
        for (builtins) |b| if (std.mem.eql(u8, ty, b)) return c.line(path, ty, "");
        // A named type: an alias here, or `Mod.Name` in an imported module.
        var name = ty;
        if (std.mem.indexOfScalar(u8, name, '(')) |p| name = name[0..p];
        var mod = m;
        if (std.mem.lastIndexOfScalar(u8, name, '.')) |dot| {
            const file = c.moduleFile(m, name[0..dot]) orelse return c.line(path, ty, "  <module not found>");
            mod = c.load(file, m.header) orelse return c.line(path, ty, "  <module not read>");
            name = name[dot + 1 ..];
        }
        for (mod.aliases) |al| {
            const head = if (std.mem.indexOfScalar(u8, al.name, '(')) |p| al.name[0..p] else al.name;
            if (std.mem.eql(u8, head, name)) return c.walk(mod, al.body, path, depth + 1);
        }
        return c.line(path, ty, "  <nominal, opaque or builtin: leaf>");
    }
};

pub fn main(init: std.process.Init) !u8 {
    var arena = std.heap.ArenaAllocator.init(init.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    if (args.len < 2) return 2;
    var c: Ctx = .{ .a = a, .io = init.io };
    const m = c.load(args[1], "") orelse return 1;
    try c.walk(m, if (args.len > 2) args[2] else "Model", "", 0);
    try Io.File.stdout().writeStreamingAll(init.io, c.out.items);
    return 0;
}

fn nested(a: std.mem.Allocator, src: []const u8, out: *std.ArrayList(parse.Alias)) !void {
    var p: usize = 0;
    while (p < src.len) {
        const nl = std.mem.indexOfScalarPos(u8, src, p, '\n') orelse src.len;
        const ln = src[p..nl];
        if (ln.len > 2 and ln[0] == '\t' and std.ascii.isUpper(ln[1])) {
            var q: usize = 1;
            while (q < ln.len and (std.ascii.isAlphanumeric(ln[q]) or ln[q] == '_')) q += 1;
            if (q < ln.len and ln[q] == '(') {
                while (q < ln.len and ln[q] != ')') q += 1;
                q += 1;
            }
            const rest = std.mem.trimStart(u8, ln[q..], " ");
            if (rest.len > 1 and rest[0] == ':' and rest[1] != '=' and rest[1] != ':') {
                // The body runs to the next line at one tab or less.
                var e = nl;
                while (e + 2 < src.len and src[e + 1] == '\t' and src[e + 2] == '\t') e = std.mem.indexOfScalarPos(u8, src, e + 1, '\n') orelse src.len;
                const b0 = @intFromPtr(rest.ptr) - @intFromPtr(src.ptr) + 1;
                try out.append(a, .{ .name = ln[1..q], .body = std.mem.trim(u8, src[b0..e], " \t\r\n") });
            }
        }
        p = nl + 1;
    }
}
