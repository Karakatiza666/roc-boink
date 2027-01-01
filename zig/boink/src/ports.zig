//! `ports.js` (or `ports.ts`) beside `app.roc`: the handlers of the app's outgoing ports. The boot
//! of the site imports it and gives it to `mount` (site.zig). This file is its build check: the
//! names that `ports.js` exports against the names that the app sends.
//!
//! | Message      | When                                                                                    |
//! |--------------|-----------------------------------------------------------------------------------------|
//! | PORT HANDLER | `port_send!` or `port_call!` with a text that `ports.js` does not export                |
//! | PORT HANDLER | `ports.js` exports `boink.nav`, the port of the router                                  |
//! | PORT NAME    | (warning) a name that is not a text literal, or not a JavaScript name: it is not checked |
//!
//! The names are read from the `.roc` files of the app directory, and from the scripts and the
//! `{...}` code of its `.boink` files. A page with no `ports.js` gets no message: it may register its
//! handlers in its own script.

const std = @import("std");
const diagm = @import("diag.zig");
const jsfilem = @import("jsfile.zig");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const eql = std.mem.eql;

/// The port of the router (core Router), which the runtime answers itself.
const router_port = "boink.nav";

/// The names of the file, in the order that wins.
const file_names = [_][]const u8{ "ports.js", "ports.ts" };

/// The `ports.js` or `ports.ts` of an app.
pub const Source = struct { file: []const u8, text: []const u8 };

/// The ports file of `app_dir`; null: it has none.
pub fn find(a: Allocator, io: Io, app_dir: []const u8) !?Source {
    for (file_names) |file| {
        const path = try std.fs.path.join(a, &.{ app_dir, file });
        const text = Io.Dir.cwd().readFileAlloc(io, path, a, .limited(16 << 20)) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        return .{ .file = file, .text = text };
    }
    return null;
}

// ---- the exports of ports.js ----

pub const Export = struct {
    name: []const u8,
    /// Byte offset of the name in the file.
    at: usize,
};

/// The named exports of `text`: `export function`, `export async function`, `export const` (and
/// `let`, `var`, `class`) and the names of an `export { a, b as c }` list. Null: boink cannot read
/// the file (esbuild or the browser tells why).
pub fn exportsOf(a: Allocator, text: []const u8) error{OutOfMemory}!?[]const Export {
    var why: []const u8 = "";
    const toks = jsfilem.code(a, text, &why) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Strip => return null,
    };
    var out: std.ArrayList(Export) = .empty;
    var depth: i32 = 0;
    for (toks, 0..) |t, k| {
        defer depth += jsfilem.step(t);
        if (depth != 0 or !jsfilem.is(toks, k, "export")) continue;
        var j = k + 1;
        if (jsfilem.is(toks, j, "{")) {
            j += 1;
            while (j < toks.len and !jsfilem.is(toks, j, "}")) : (j += 1) {
                if (jsfilem.is(toks, j, ",")) continue;
                if (jsfilem.is(toks, j + 1, "as")) j += 2;
                if (j >= toks.len) break;
                const quoted = toks[j].type == .str;
                const name = if (quoted) toks[j].value[1 .. toks[j].value.len - 1] else toks[j].value;
                if (!eql(u8, name, "default")) try out.append(a, .{ .name = name, .at = toks[j].start });
            }
            continue;
        }
        if (jsfilem.is(toks, j, "async")) j += 1;
        const declares = for ([_][]const u8{ "function", "const", "let", "var", "class" }) |word| {
            if (jsfilem.is(toks, j, word)) break true;
        } else false;
        if (!declares) continue;
        j += 1;
        if (jsfilem.is(toks, j, "*")) j += 1;
        if (j < toks.len and toks[j].type == .name) try out.append(a, .{ .name = toks[j].value, .at = toks[j].start });
    }
    return out.items;
}

// ---- the ports that the app sends ----

pub const Call = struct {
    /// Byte offset of the receiver (`ctx` in `ctx.port_send!`).
    at: usize,
    receiver: []const u8,
    /// `port_send!` or `port_call!`.
    func: []const u8,
    /// The text of the name; null: it is not a text literal.
    name: ?[]const u8,

    /// `Ctx.port_send!(ctx, name, ...)`: the name is the second argument.
    fn isModuleForm(c: Call) bool {
        return c.receiver.len > 0 and std.ascii.isUpper(c.receiver[0]);
    }
};

pub const Lang = enum { roc, template };

/// The offsets of the bytes of `src` that are code: not in a comment or a literal. A template
/// has code in its `<script>` blocks and in `{...}`.
pub const CodeBytes = struct {
    src: []const u8,
    lang: Lang,
    i: usize = 0,
    in_script: bool = false,
    /// Open braces of the markup.
    depth: usize = 0,

    pub fn of(src: []const u8, lang: Lang) CodeBytes {
        return .{ .src = src, .lang = lang, .in_script = lang == .roc };
    }

    pub fn next(c: *CodeBytes) ?usize {
        const src = c.src;
        while (c.i < src.len) {
            const at = c.i;
            const rest = src[at..];
            const is_code = c.in_script or c.depth > 0;
            if (c.lang == .template and c.in_script and std.mem.startsWith(u8, rest, "</script>")) {
                c.in_script = false;
                c.i += "</script>".len;
            } else if (!is_code and std.mem.startsWith(u8, rest, "<!--")) {
                c.i = after(src, at, "-->");
            } else if (!is_code and std.mem.startsWith(u8, rest, "<style")) {
                c.i = after(src, at, "</style>");
            } else if (!is_code and std.mem.startsWith(u8, rest, "<script")) {
                c.i = after(src, at, ">");
                c.in_script = true;
            } else if (is_code and skipped(src, at) > at) {
                c.i = skipped(src, at);
            } else if (c.lang == .template and !c.in_script and src[at] == '{') {
                c.depth += 1;
                c.i += 1;
                // `{#if`: the `#` starts a block, not a comment.
                if (c.i < src.len and src[c.i] == '#') c.i += 1;
            } else if (c.lang == .template and !c.in_script and src[at] == '}') {
                c.depth -|= 1;
                c.i += 1;
            } else {
                c.i += 1;
                if (is_code) return at;
            }
        }
        return null;
    }
};

/// The calls of `src` (`CodeBytes`).
pub fn callsOf(a: Allocator, src: []const u8, lang: Lang) error{OutOfMemory}![]const Call {
    var out: std.ArrayList(Call) = .empty;
    var bytes: CodeBytes = .of(src, lang);
    while (bytes.next()) |i| {
        if (src[i] == '.') if (callAt(src, i)) |call| try out.append(a, call);
    }
    return out.items;
}

/// The offset after the next `end` from `i`, or the end of `src`.
fn after(src: []const u8, i: usize, end: []const u8) usize {
    return if (std.mem.indexOfPos(u8, src, i, end)) |at| at + end.len else src.len;
}

/// The offset after the comment or literal of Roc that starts at `i`; `i` when none does.
pub fn skipped(src: []const u8, i: usize) usize {
    if (src[i] == '#' or std.mem.startsWith(u8, src[i..], "\\\\")) return std.mem.indexOfScalarPos(u8, src, i, '\n') orelse src.len;
    if (src[i] != '"' and src[i] != '\'') return i;
    var j = i + 1;
    while (j < src.len and src[j] != '\n') : (j += 1) {
        if (src[j] == '\\') j += 1 else if (src[j] == src[i]) return j + 1;
    }
    return i + 1;
}

/// The offset of the first byte from `i` that is no blank and no comment.
pub fn skipBlanks(src: []const u8, i: usize) usize {
    var j = i;
    while (j < src.len) {
        if (std.ascii.isWhitespace(src[j])) j += 1 else if (src[j] == '#') j = skipped(src, j) else break;
    }
    return j;
}

/// The offset after the comma that ends the argument at `i`; null: the call ends there.
fn nextArgument(src: []const u8, i: usize) ?usize {
    var depth: usize = 0;
    var j = i;
    while (j < src.len) {
        const past = skipped(src, j);
        if (past > j) {
            j = past;
            continue;
        }
        switch (src[j]) {
            '(', '[', '{' => depth += 1,
            ')', ']', '}' => if (depth == 0) return null else {
                depth -= 1;
            },
            ',' => if (depth == 0) return j + 1,
            else => {},
        }
        j += 1;
    }
    return null;
}

/// The text of the literal at `i` when it is the whole argument.
pub fn literalAt(src: []const u8, i: usize) ?[]const u8 {
    if (i >= src.len or src[i] != '"') return null;
    const end = skipped(src, i);
    if (end < i + 2 or src[end - 1] != '"') return null;
    const name = src[i + 1 .. end - 1];
    if (std.mem.indexOf(u8, name, "${") != null) return null;
    const next = skipBlanks(src, end);
    return if (next < src.len and (src[next] == ',' or src[next] == ')')) name else null;
}

pub fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

/// The call `<receiver>.port_send!(` or `.port_call!(` whose dot is at `dot`.
fn callAt(src: []const u8, dot: usize) ?Call {
    const func = for ([_][]const u8{ "port_send!", "port_call!" }) |f| {
        if (std.mem.startsWith(u8, src[dot + 1 ..], f)) break f;
    } else return null;
    const open = dot + 1 + func.len;
    if (open >= src.len or src[open] != '(') return null;
    var end = dot;
    while (end > 0 and std.ascii.isWhitespace(src[end - 1])) end -= 1;
    var start = end;
    while (start > 0 and isWord(src[start - 1])) start -= 1;
    var call: Call = .{ .at = if (start < end) start else dot, .receiver = src[start..end], .func = func, .name = null };
    var arg = skipBlanks(src, open + 1);
    if (call.isModuleForm()) arg = skipBlanks(src, nextArgument(src, arg) orelse return call);
    call.name = literalAt(src, arg);
    return call;
}

pub fn isJsName(name: []const u8) bool {
    if (name.len == 0 or std.ascii.isDigit(name[0])) return false;
    for (name) |c| if (!(isWord(c) or c == '$' or c >= 0x80)) return false;
    return true;
}

// ---- the check ----

pub const Said = struct { text: []const u8 = "", errors: u32 = 0 };

/// The messages about `ports` and the sends of the app in `app_dir`. `out_dir`: the directory
/// of the site, which holds no source.
pub fn check(a: Allocator, io: Io, app_dir: []const u8, out_dir: []const u8, ports: Source) !Said {
    var said: Said = .{};
    var out: std.ArrayList(u8) = .empty;
    const exports = try exportsOf(a, ports.text) orelse return said;
    var names: std.StringHashMapUnmanaged(void) = .empty;
    {
        var d: diagm.Diag = .{ .gpa = a, .file = try shownPath(a, app_dir, ports.file), .src = ports.text };
        for (exports) |x| {
            try names.put(a, x.name, {});
            if (eql(u8, x.name, router_port)) if (d.report(x.at, "PORT HANDLER", "The port `" ++ router_port ++ "` belongs to the router: {s} cannot export it.", .{ports.file}) == error.OutOfMemory) return error.OutOfMemory;
        }
        try out.appendSlice(a, d.out.items);
        said.errors += d.errors;
    }
    var files: std.ArrayList([]const u8) = .empty;
    try sourceFiles(a, io, app_dir, "", out_dir, &files);
    std.mem.sort([]const u8, files.items, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lt);
    for (files.items) |file| {
        const src = try Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ app_dir, file }), a, .limited(64 << 20));
        const calls = try callsOf(a, src, if (std.mem.endsWith(u8, file, ".roc")) .roc else .template);
        var d: diagm.Diag = .{ .gpa = a, .file = try shownPath(a, app_dir, file), .src = src };
        for (calls) |c| {
            const before_name = if (c.isModuleForm()) "..., " else "";
            const name = c.name orelse {
                try d.warn(c.at, "PORT NAME", "`{s}.{s}`: the port name is not a text literal, so boink does not check it against {s}.", .{ c.receiver, c.func, ports.file });
                continue;
            };
            if (eql(u8, name, router_port) or names.contains(name)) continue;
            if (!isJsName(name)) {
                try d.warn(c.at, "PORT NAME", "`{s}` is not a JavaScript name, so {s} cannot export its handler and boink does not check it. Register it in your own script with `app.onPort`.", .{ name, ports.file });
                continue;
            }
            if (d.report(c.at, "PORT HANDLER", "`{s}.{s}({s}\"{s}\", ...)`: {s} has no `export function {s}`.", .{ c.receiver, c.func, before_name, name, ports.file, name }) == error.OutOfMemory) return error.OutOfMemory;
        }
        try out.appendSlice(a, d.out.items);
        said.errors += d.errors;
    }
    said.text = out.items;
    return said;
}

pub fn shownPath(a: Allocator, app_dir: []const u8, file: []const u8) ![]const u8 {
    return if (eql(u8, app_dir, ".")) file else std.fs.path.join(a, &.{ app_dir, file });
}

/// The `.roc` and `.boink` files below `rel` of the app directory, but those of dot directories,
/// packages, `www/`, the site and another app.
pub fn sourceFiles(a: Allocator, io: Io, app_dir: []const u8, rel: []const u8, out_dir: []const u8, out: *std.ArrayList([]const u8)) !void {
    const path = if (rel.len == 0) app_dir else try std.fs.path.join(a, &.{ app_dir, rel });
    var dir = Io.Dir.cwd().openDir(io, path, .{ .iterate = true }) catch return;
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |e| {
        if (e.name[0] == '.') continue;
        const child = if (rel.len == 0) try a.dupe(u8, e.name) else try std.fs.path.join(a, &.{ rel, e.name });
        if (e.kind == .directory) {
            if (eql(u8, e.name, "node_modules") or eql(u8, child, "www") or eql(u8, child, out_dir)) continue;
            const own_app = try std.fs.path.join(a, &.{ app_dir, child, "app.roc" });
            if (Io.Dir.cwd().access(io, own_app, .{})) |_| continue else |_| {}
            try sourceFiles(a, io, app_dir, child, out_dir, out);
        } else if (std.mem.endsWith(u8, e.name, ".roc") or std.mem.endsWith(u8, e.name, ".boink")) {
            try out.append(a, child);
        }
    }
}

// ---- tests ----

const testing = std.testing;

fn expectNames(a: Allocator, calls: []const Call, want: []const ?[]const u8) !void {
    var got: std.ArrayList(u8) = .empty;
    var wanted: std.ArrayList(u8) = .empty;
    for (calls) |c| try got.print(a, "{s}\n", .{c.name orelse "?"});
    for (want) |w| try wanted.print(a, "{s}\n", .{w orelse "?"});
    try testing.expectEqualStrings(wanted.items, got.items);
}

test "ports: the export names of each form; comments, texts and inner blocks have none" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const text =
        \\// export function no_line(v) {}
        \\/* export const no_block = 1; */
        \\const t = `
        \\export function no_template() {}
        \\`;
        \\export function theme(value) { if (value) { const inner = 1; } }
        \\export async function share(text) {}
        \\export const log = (v) => v;
        \\const a = 1;
        \\export { a as alias, t };
        \\export default (app) => {};
    ;
    var got: std.ArrayList(u8) = .empty;
    for ((try exportsOf(a, text)).?) |x| try got.print(a, "{s} ", .{x.name});
    try testing.expectEqualStrings("theme share log alias t ", got.items);
}

test "ports: the names of the calls, in the method and the module form" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const roc =
        \\# ctx.port_send!("no_comment", v)
        \\f! = |ctx| {
        \\    ctx.port_send!("a", v)
        \\    Ctx.port_send!(ctx, "b", v)
        \\    r = Await.port_call!(aw, "c", v)
        \\    pf.Ctx.port_send!(make(ctx, 1), # the name
        \\        "d", v)
        \\    ctx.port_send!(name, v)
        \\    ctx.port_send!("e${x}", v)
        \\    ctx.port_send!("f".concat(x), v)
        \\    say("ctx.port_send!(\"no_text\", v)")
        \\}
        \\port_send! : Cmd, Str, Str => {}
    ;
    try expectNames(a, try callsOf(a, roc, .roc), &.{ "a", "b", "c", "d", null, null, null });
    const template =
        \\<script lang="roc">
        \\go! = |ctx| ctx.port_send!("script", "")
        \\</script>
        \\<!-- {ctx.port_send!("no_html_comment", "")} -->
        \\<style>a { color: red }</style>
        \\<p>Call ctx.port_send!("no_markup", x) here: 5" wide</p>
        \\{#if on}<button onclick={|ctx| ctx.port_send!("handler", "}")}>Go</button>{/if}
        \\<p>ctx.port_send!("no_after", x)</p>
    ;
    try expectNames(a, try callsOf(a, template, .template), &.{ "script", "handler" });
}

test "ports: PORT HANDLER at the call, PORT NAME, and boink.nav exported" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    for ([_][]const u8{ "routes", "other", "dist" }) |d| try tmp.dir.createDirPath(io, d);
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = "go! = |ctx| {\n    ctx.port_send!(\"theme\", \"x\")\n    ctx.port_send!(\"boink.nav\", \"x\")\n    ctx.port_send!(\"gone\", \"x\")\n}\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "routes/Page.boink", .data = "<script lang=\"roc\">\nf! = |ctx, n| Ctx.port_send!(ctx, n, \"\")\ng! = |ctx| ctx.port_send!(\"a-b\", \"\")\nh! = |ctx| Ctx.port_send!(ctx, \"lost\", \"\")\n</script>\n" });
    // Another app and the site are not this app's source.
    try tmp.dir.writeFile(io, .{ .sub_path = "other/app.roc", .data = "f! = |ctx| ctx.port_send!(\"of_other\", \"\")\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "dist/x.roc", .data = "f! = |ctx| ctx.port_send!(\"of_dist\", \"\")\n" });

    const said = try check(a, io, app_dir, "dist", .{ .file = "ports.js", .text = "export function theme() {}\n" });
    try testing.expectEqual(@as(u32, 2), said.errors);
    const has = struct {
        fn f(text: []const u8, part: []const u8) !void {
            testing.expect(std.mem.indexOf(u8, text, part) != null) catch |e| {
                std.debug.print("`{s}` not in:\n{s}\n", .{ part, text });
                return e;
            };
        }
    }.f;
    try has(said.text, "app.roc:4:5\n");
    try has(said.text, "`ctx.port_send!(\"gone\", ...)`: ports.js has no `export function gone`.");
    try has(said.text, "`Ctx.port_send!(..., \"lost\", ...)`: ports.js has no `export function lost`.");
    try has(said.text, "PORT NAME ── ");
    try has(said.text, "the port name is not a text literal");
    try has(said.text, "`a-b` is not a JavaScript name");
    try testing.expect(std.mem.indexOf(u8, said.text, "of_") == null);

    const reserved = try check(a, io, app_dir, "dist", .{ .file = "ports.js", .text = "const n = 1;\nexport { n as theme, n as gone, n as lost, n as 'boink.nav' };\n" });
    try testing.expectEqual(@as(u32, 1), reserved.errors);
    try has(reserved.text, "ports.js:2:");
    try has(reserved.text, "belongs to the router");
}
