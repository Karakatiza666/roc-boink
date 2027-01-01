//! JS effect modules (site/content/web/javascript-effects.md): a Roc module declares endpoints
//! with `Js.call("Pdf.text")` and `Js.events`, and `Pdf.js` (or `Pdf.ts`) beside it implements
//! them. This file is their build check, and it gives site.zig the files to put into the site.
//!
//! | Message            | When                                                                     |
//! |--------------------|--------------------------------------------------------------------------|
//! | JS EFFECT NAME     | the name is not a text literal `"Module.export"`, or two files take one  |
//! |                    | module name                                                              |
//! | JS EFFECT FILE     | there is no `Module.js` or `Module.ts` beside the Roc file               |
//! | JS EFFECT EXPORT   | the file has no export of that name                                      |
//! | JS EFFECT DEFAULT  | (warning) the file has a default export, which is not used               |
//! | JS EFFECT BUILTIN  | (warning) the file uses a browser API that core has; `// boink-allow: x` |
//! |                    | on the line stops it                                                     |
//! | JS EFFECT PLATFORM | a build or check for a platform with no JS, and the app imports a module |
//! |                    | that declares an effect (`platformCheck`)                                |
//!
//! The names are read from the `.roc` files and the `<script>` blocks of the templates of the app,
//! with the code scanner of ports.zig.
//!
//! A package with effect modules is copied like a package with templates (main.zig `stageAt`), and
//! `prefixNames` puts the key of the package before each name of the copy, so two packages with a
//! `Maps` module do not clash:
//!
//! | Module of    | Name in the source | Name in the copy and in the table `fx` of the site |
//! |--------------|--------------------|----------------------------------------------------|
//! | the app      | `Maps.find`        | `Maps.find`, `Maps`                                |
//! | `maps`       | `Maps.find`        | `maps/Maps.find`, `maps/Maps`                      |
//! | `ui` of `maps` | `Maps.find`      | `maps/ui/Maps.find`, `maps/ui/Maps`                |

const std = @import("std");
const diagm = @import("diag.zig");
const importsm = @import("imports.zig");
const jsfilem = @import("jsfile.zig");
const jsstrip = @import("jsstrip.zig");
const portsm = @import("ports.zig");
const sortm = @import("sort.zig");
const sitem = @import("site.zig");
const runnerm = @import("runner.zig");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const eql = std.mem.eql;

/// The file in the copy of a package that holds the directory of the package (absolute).
pub const from_file = "boink-from";

/// The JS file of one module name, for example `Pdf.js` for `Js.call("Pdf.text")`.
pub const Module = struct {
    /// `Pdf`, or `maps/Pdf` of the package `maps`: its name in the table `fx` of the site.
    id: []const u8,
    /// From the app directory; of a package, the file in its copy.
    file: []const u8,
    text: []const u8,
};

pub const Said = struct {
    text: []const u8 = "",
    errors: u32 = 0,
    /// The files of the declarations that have one, in the order of their keys and names.
    modules: []const Module = &.{},
};

/// A `Js.call` or `Js.events` in a Roc source.
const Decl = struct {
    /// Byte offset of `Js`.
    at: usize,
    /// `call` or `events`.
    func: []const u8,
    /// The text of the name; null: it is not a text literal.
    name: ?[]const u8,
    /// Byte offset of the name, when there is one.
    name_at: usize,
};

/// The declarations of `src`. Only a source that imports core `Js` has any.
fn declsOf(a: Allocator, src: []const u8, lang: portsm.Lang) error{OutOfMemory}![]const Decl {
    var out: std.ArrayList(Decl) = .empty;
    const alias = try jsAlias(a, src, lang) orelse return out.items;
    var bytes: portsm.CodeBytes = .of(src, lang);
    while (bytes.next()) |i| {
        if (!std.mem.startsWith(u8, src[i..], alias) or (i > 0 and portsm.isWord(src[i - 1]))) continue;
        const rest = src[i + alias.len ..];
        const func: []const u8 = if (std.mem.startsWith(u8, rest, ".call(")) "call" else if (std.mem.startsWith(u8, rest, ".events(")) "events" else continue;
        const arg = portsm.skipBlanks(src, i + alias.len + 1 + func.len + 1);
        try out.append(a, .{ .at = i, .func = func, .name = portsm.literalAt(src, arg), .name_at = arg + 1 });
    }
    return out.items;
}

/// The name that `src` gives core `Js`: `Js`, or the `X` of `import core.Js as X`.
fn jsAlias(a: Allocator, src: []const u8, lang: portsm.Lang) error{OutOfMemory}!?[]const u8 {
    for (try importsOf(a, src, lang)) |x| {
        if (!std.mem.endsWith(u8, x.name, ".Js")) continue;
        const rest = std.mem.trimStart(u8, src[x.end..], " \t");
        if (!std.mem.startsWith(u8, rest, "as ")) return "Js";
        const alias = std.mem.trimStart(u8, rest["as ".len..], " \t");
        var n: usize = 0;
        while (n < alias.len and portsm.isWord(alias[n])) n += 1;
        return alias[0..n];
    }
    return null;
}

const Import = struct {
    /// Byte offset of `import`.
    at: usize,
    /// `X`, `pkg.X`, or a path such as `/lib/services/X` (imports.zig).
    name: []const u8,
    /// Byte offset after the name.
    end: usize,
};

/// The `import` lines of the Roc code of `src`; not the imports of files.
fn importsOf(a: Allocator, src: []const u8, lang: portsm.Lang) error{OutOfMemory}![]const Import {
    var out: std.ArrayList(Import) = .empty;
    var bytes: portsm.CodeBytes = .of(src, lang);
    while (bytes.next()) |i| {
        if (!std.mem.startsWith(u8, src[i..], "import ")) continue;
        const line_start = if (std.mem.lastIndexOfScalar(u8, src[0..i], '\n')) |nl| nl + 1 else 0;
        if (std.mem.trim(u8, src[line_start..i], " \t").len > 0) continue;
        var start = i + "import ".len;
        while (start < src.len and src[start] == ' ') start += 1;
        var end = start;
        while (end < src.len and (portsm.isWord(src[end]) or src[end] == '.' or src[end] == '/')) end += 1;
        if (end > start) try out.append(a, .{ .at = i, .name = src[start..end], .end = end });
    }
    return out.items;
}

fn langOf(file: []const u8) portsm.Lang {
    return if (std.mem.endsWith(u8, file, ".boink")) .template else .roc;
}

// ---- packages ----

/// The Roc source `src` of a package copy with `key/` before each name of a declaration. A name
/// that is no `Module.export` stays, so `check` tells of it.
pub fn prefixNames(a: Allocator, src: []const u8, key: []const u8) error{OutOfMemory}![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var done: usize = 0;
    for (try declsOf(a, src, .roc)) |decl| {
        if (splitName(decl.name orelse continue) == null) continue;
        try out.print(a, "{s}{s}/", .{ src[done..decl.name_at], key });
        done = decl.name_at;
    }
    if (done == 0) return src;
    try out.appendSlice(a, src[done..]);
    return out.items;
}

/// Whether boink copies the package in `dir` into the copy of the app: it has templates, or a
/// module of it declares an effect, beside its header file `main` or where the imports lead.
pub fn isCopiedPackage(a: Allocator, io: Io, dir: []const u8, main: []const u8) !bool {
    var d = Io.Dir.cwd().openDir(io, dir, .{ .iterate = true }) catch return false;
    defer d.close(io);
    var it = d.iterate();
    while (try it.next(io)) |e| {
        if (e.kind != .file and e.kind != .sym_link) continue;
        if (std.mem.endsWith(u8, e.name, ".boink")) return true;
        if (!std.mem.endsWith(u8, e.name, ".roc")) continue;
        const src = try readFrom(a, io, dir, e.name) orelse continue;
        if ((try declsOf(a, src, .roc)).len > 0) return true;
    }
    for (try importsm.nestedOf(a, io, try std.fs.path.join(a, &.{ dir, main }))) |f| {
        if (f.kind == .boink or (try declsOf(a, f.src, .roc)).len > 0) return true;
    }
    return false;
}

// ---- the check of the files ----

/// The module part and the export part of `name`, when it has the form `Module.export`.
fn splitName(name: []const u8) ?struct { []const u8, []const u8 } {
    const dot = std.mem.indexOfScalar(u8, name, '.') orelse return null;
    const module = name[0..dot];
    const function = name[dot + 1 ..];
    if (module.len == 0 or !std.ascii.isUpper(module[0])) return null;
    for (module) |c| if (!portsm.isWord(c)) return null;
    return if (portsm.isJsName(function)) .{ module, function } else null;
}

const Effect = struct {
    file: []const u8,
    /// `file` as the messages name it.
    shown: []const u8,
    text: []const u8,
    /// The names that the file exports; null: boink cannot tell them.
    exports: ?[]const portsm.Export,
};

/// A source file that can declare effects.
const Source = struct {
    /// The directory of the app, or of the package.
    root: []const u8,
    /// From `root`.
    file: []const u8,
    /// The package (`maps`, `maps/ui`); empty for the app.
    package: []const u8 = "",
    /// The directory of the package's copy, from the app directory; empty for the app.
    copy_dir: []const u8 = "",
};

/// The source files of the app in `app_dir`, then those of each package that the build of the app
/// `name` copied. `out_dir`: the directory of the site, which holds no source.
fn sourcesOf(a: Allocator, io: Io, app_dir: []const u8, out_dir: []const u8, name: []const u8) ![]const Source {
    const cwd = try std.process.currentPathAlloc(io, a);
    var packages: std.ArrayList(Source) = .empty;
    var package_dirs: std.ArrayList([]const u8) = .empty;
    for (try sitem.packageDirs(a, io, app_dir, name)) |d| {
        const from = try readFrom(a, io, app_dir, try std.fs.path.join(a, &.{ d.dir, from_file })) orelse continue;
        try package_dirs.append(a, from);
        const root = try std.fs.path.relativeAlloc(a, cwd, null, cwd, from);
        // A package's modules are in its root, and below it those that the build copied (main.zig `stageAt`).
        var dir = Io.Dir.cwd().openDir(io, from, .{ .iterate = true }) catch continue;
        defer dir.close(io);
        var it = dir.iterate();
        var files: std.ArrayList([]const u8) = .empty;
        while (try it.next(io)) |e| {
            if (e.kind != .file and e.kind != .sym_link) continue;
            const is_template = std.mem.endsWith(u8, e.name, ".boink");
            if (!is_template and !std.mem.endsWith(u8, e.name, ".roc")) continue;
            // `Foo.roc` beside `Foo.boink` is an older boink's output.
            if (!is_template) {
                const template = try std.mem.concat(a, u8, &.{ std.fs.path.stem(e.name), ".boink" });
                if (dir.access(io, template, .{})) |_| continue else |_| {}
            }
            try files.append(a, try a.dupe(u8, e.name));
        }
        const record = try readFrom(a, io, app_dir, try std.fs.path.join(a, &.{ d.dir, importsm.record_name })) orelse "";
        try files.appendSlice(a, try importsm.recordedFiles(a, record));
        sortm.texts(files.items);
        for (files.items) |file| try packages.append(a, .{ .root = root, .file = file, .package = d.package, .copy_dir = d.dir });
    }

    var files: std.ArrayList([]const u8) = .empty;
    try portsm.sourceFiles(a, io, app_dir, "", out_dir, &files);
    sortm.texts(files.items);
    var out: std.ArrayList(Source) = .empty;
    for (files.items) |file| {
        // A package inside the app directory is read as a package, not as a part of the app.
        const path = try std.fs.path.resolveAlloc(a, &.{ cwd, app_dir, file });
        for (package_dirs.items) |dir| {
            if (path.len > dir.len and std.mem.startsWith(u8, path, dir) and std.fs.path.isSep(path[dir.len])) break;
        } else try out.append(a, .{ .root = app_dir, .file = file });
    }
    try out.appendSlice(a, packages.items);
    return out.items;
}

/// The declarations and the JS files of the app in `app_dir` and of its packages (`sourcesOf`).
pub fn check(a: Allocator, io: Io, app_dir: []const u8, out_dir: []const u8, name: []const u8) !Said {
    var effects: std.StringArrayHashMapUnmanaged(Effect) = .empty;
    var out: std.ArrayList(u8) = .empty;
    var errors: u32 = 0;
    for (try sourcesOf(a, io, app_dir, out_dir, name)) |source| {
        const src = try Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ source.root, source.file }), a, .limited(64 << 20));
        const decls = try declsOf(a, src, langOf(source.file));
        if (decls.len == 0) continue;
        var d: diagm.Diag = .{ .gpa = a, .file = try portsm.shownPath(a, source.root, source.file), .src = src };
        for (decls) |decl| {
            checkDecl(a, io, &d, source, decl, &effects, &out) catch |e| switch (e) {
                error.Reported => {},
                else => |x| return x,
            };
        }
        try out.appendSlice(a, d.out.items);
        errors += d.errors;
    }
    const ids = try a.dupe([]const u8, effects.keys());
    sortm.texts(ids);
    var modules: std.ArrayList(Module) = .empty;
    for (ids) |id| {
        const x = effects.get(id).?;
        try modules.append(a, .{ .id = id, .file = x.file, .text = x.text });
    }
    return .{ .text = out.items, .errors = errors, .modules = modules.items };
}

/// Check one declaration of `source`; load its JS file into `effects` when it is new, with the
/// messages about that file in `out`.
fn checkDecl(a: Allocator, io: Io, d: *diagm.Diag, source: Source, decl: Decl, effects: *std.StringArrayHashMapUnmanaged(Effect), out: *std.ArrayList(u8)) !void {
    const parts = if (decl.name) |n| splitName(n) else null;
    const module, const function = parts orelse return d.report(decl.at, "JS EFFECT NAME", "`Js.{s}({s})`: write the name as a literal \"Module.export\", such as `Js.{s}(\"Pdf.text\")`; boink checks it against Pdf.js.", .{ decl.func, if (decl.name) |n| try std.fmt.allocPrint(a, "\"{s}\"", .{n}) else "name", decl.func });
    const name = decl.name.?;
    const dir = std.fs.path.dirname(source.file) orelse "";
    const found = for (jsfilem.extensions) |ext| {
        const rel = try std.fs.path.join(a, &.{ dir, try std.mem.concat(a, u8, &.{ module, ext }) });
        const text = try readFrom(a, io, source.root, rel) orelse continue;
        break .{ rel, text };
    } else return d.report(decl.at, "JS EFFECT FILE", "`Js.{s}(\"{s}\")`: there is no {s}.js or {s}.ts beside {s}.", .{ decl.func, name, module, module, std.fs.path.basename(source.file) });
    const rel, const text = found;

    const id = if (source.package.len == 0) module else try std.fmt.allocPrint(a, "{s}/{s}", .{ source.package, module });
    const file = try std.fs.path.join(a, &.{ source.copy_dir, rel });
    // An app's file from the app directory; a package's with the directory of the package.
    const shown = if (source.package.len == 0) rel else try portsm.shownPath(a, source.root, rel);
    const entry = try effects.getOrPut(a, id);
    if (!entry.found_existing) {
        entry.value_ptr.* = .{ .file = file, .shown = shown, .text = text, .exports = try exportsOf(a, text) };
        try checkFile(a, try portsm.shownPath(a, source.root, rel), text, std.fs.path.basename(source.file), out);
    } else if (!eql(u8, entry.value_ptr.file, file)) {
        return d.report(decl.at, "JS EFFECT NAME", "`{s}` names two files: {s} and {s}. Rename one module.", .{ module, entry.value_ptr.shown, shown });
    }
    const exports = entry.value_ptr.exports orelse return;
    var listed: std.ArrayList(u8) = .empty;
    for (exports) |x| {
        if (eql(u8, x.name, function)) return;
        try listed.print(a, "{s}{s}", .{ if (listed.items.len == 0) "" else ", ", x.name });
    }
    return d.report(decl.at, "JS EFFECT EXPORT", "{s} has no `export function {s}` (for `Js.{s}(\"{s}\")`). Exports: {s}.", .{ shown, function, decl.func, name, if (listed.items.len == 0) "none" else listed.items });
}

/// `portsm.exportsOf`, and null too for a file with `export *`, whose names are in another file.
fn exportsOf(a: Allocator, text: []const u8) error{OutOfMemory}!?[]const portsm.Export {
    const toks = try tokensOf(a, text) orelse return null;
    for (0..toks.len) |k| if (jsfilem.is(toks, k, "export") and jsfilem.is(toks, k + 1, "*")) return null;
    return portsm.exportsOf(a, text);
}

fn tokensOf(a: Allocator, text: []const u8) error{OutOfMemory}!?[]const jsstrip.Token {
    var why: []const u8 = "";
    return jsfilem.code(a, text, &why) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Strip => null,
    };
}

/// A browser API that core has.
const Builtin = struct {
    /// The tokens of a use of it.
    tokens: []const []const u8,
    /// The name in the message and after `boink-allow:`.
    name: []const u8,
    /// What to use.
    instead: []const u8,
};

const http = "core `Http` (it has cancel, retry and tests)";
const stored = "`Stored` or `<boink:persist>`";
const media = "core `Media`";
const random = "`Io.random_bytes!` or `Io.uuid!`";

const builtins = [_]Builtin{
    .{ .tokens = &.{ "fetch", "(" }, .name = "fetch", .instead = http },
    .{ .tokens = &.{"XMLHttpRequest"}, .name = "XMLHttpRequest", .instead = http },
    .{ .tokens = &.{ "new", "WebSocket" }, .name = "WebSocket", .instead = "`pf.WebSocket`" },
    .{ .tokens = &.{"localStorage"}, .name = "localStorage", .instead = stored },
    .{ .tokens = &.{"sessionStorage"}, .name = "sessionStorage", .instead = stored },
    .{ .tokens = &.{ "navigator", ".", "clipboard" }, .name = "navigator.clipboard", .instead = "core `Clipboard`" },
    .{ .tokens = &.{"getUserMedia"}, .name = "getUserMedia", .instead = media },
    .{ .tokens = &.{"MediaRecorder"}, .name = "MediaRecorder", .instead = media },
    .{ .tokens = &.{ "crypto", ".", "subtle" }, .name = "crypto.subtle", .instead = "`Io.digest!` or core `Hmac`" },
    .{ .tokens = &.{ "crypto", ".", "getRandomValues" }, .name = "crypto.getRandomValues", .instead = random },
    .{ .tokens = &.{ "crypto", ".", "randomUUID" }, .name = "crypto.randomUUID", .instead = random },
    .{ .tokens = &.{"ResizeObserver"}, .name = "ResizeObserver", .instead = "the `onsize` event" },
    .{ .tokens = &.{"IntersectionObserver"}, .name = "IntersectionObserver", .instead = "the `onvisible` event" },
    .{ .tokens = &.{ "matchMedia", "(" }, .name = "matchMedia", .instead = "`<boink:media>` or `<boink:match>`" },
    .{ .tokens = &.{ "history", ".", "pushState" }, .name = "history.pushState", .instead = "`Router`" },
    .{ .tokens = &.{ "history", ".", "replaceState" }, .name = "history.replaceState", .instead = "`Router`" },
    .{ .tokens = &.{ "document", ".", "title" }, .name = "document.title", .instead = "`<boink:title>`" },
    .{ .tokens = &.{ "navigator", ".", "locks" }, .name = "navigator.locks", .instead = "`Io.exclusive!`" },
};

fn uses(toks: []const jsstrip.Token, k: usize, b: Builtin) bool {
    for (b.tokens, 0..) |t, i| if (!jsfilem.is(toks, k + i, t)) return false;
    if (k == 0) return true;
    // A function of the file with the name, such as the endpoint `export function fetch(`.
    if (jsfilem.is(toks, k - 1, "function")) return false;
    // A member of another object, but `window.fetch`. `getUserMedia` is always a member.
    if (!jsfilem.is(toks, k - 1, ".") or eql(u8, b.name, "getUserMedia")) return true;
    for ([_][]const u8{ "window", "globalThis", "self" }) |global| if (k > 1 and jsfilem.is(toks, k - 2, global)) return true;
    return false;
}

/// The line of `text` at byte `at` has `boink-allow:` and `name` after it.
fn isAllowed(text: []const u8, at: usize, name: []const u8) bool {
    const start = if (std.mem.lastIndexOfScalar(u8, text[0..at], '\n')) |nl| nl + 1 else 0;
    const end = std.mem.indexOfScalarPos(u8, text, at, '\n') orelse text.len;
    const line = text[start..end];
    const mark = std.mem.indexOf(u8, line, "boink-allow:") orelse return false;
    return std.mem.indexOf(u8, line[mark..], name) != null;
}

/// The warnings about the JS file `rel` of the module of `roc_file`.
fn checkFile(a: Allocator, rel: []const u8, text: []const u8, roc_file: []const u8, out: *std.ArrayList(u8)) !void {
    const toks = try tokensOf(a, text) orelse return;
    var d: diagm.Diag = .{ .gpa = a, .file = rel, .src = text };
    if (jsfilem.hasDefault(toks)) {
        const at = for (toks, 0..) |t, k| {
            if (jsfilem.is(toks, k, "default")) break t.start;
        } else 0;
        try d.warn(at, "JS EFFECT DEFAULT", "{s} is the JS of {s}: its default export is not used.", .{ rel, roc_file });
    }
    for (toks, 0..) |t, k| for (builtins) |b| {
        if (!uses(toks, k, b) or isAllowed(text, t.start, b.name)) continue;
        try d.warn(t.start, "JS EFFECT BUILTIN", "{s}:{d} uses `{s}`: use {s}. Write `// boink-allow: {s}` on the line if the SDK needs it.", .{ rel, diagm.lineCol(text, t.start).line, b.name, b.instead, b.name });
    };
    try out.appendSlice(a, d.out.items);
}

// ---- platforms with no JS ----

/// Where the imports of a file resolve: the directory and the header of the package or app that
/// holds it, both from the app directory.
const Scope = struct { dir: []const u8, header: []const u8 };

const Node = struct {
    /// From the app directory.
    file: []const u8,
    scope: Scope,
    /// The node that imports this one first, and the line of the import; null: a root.
    from: ?struct { node: usize, line: u32 } = null,
};

/// The message JS EFFECT PLATFORM for each effect declaration in the modules that the app
/// `app_file` of `app_dir` imports, directly or through others. `platform` names the target.
pub fn platformCheck(a: Allocator, io: Io, app_dir: []const u8, app_file: []const u8, out_dir: []const u8, platform: []const u8) !Said {
    const app_src = try readFrom(a, io, app_dir, app_file) orelse return .{};
    const app_scope: Scope = .{ .dir = "", .header = app_src };
    var nodes: std.ArrayList(Node) = .empty;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    try nodes.append(a, .{ .file = app_file, .scope = app_scope });
    var templates: std.ArrayList([]const u8) = .empty;
    try portsm.sourceFiles(a, io, app_dir, "", out_dir, &templates);
    std.mem.sort([]const u8, templates.items, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lt);
    for (templates.items) |t| if (std.mem.endsWith(u8, t, ".boink")) try nodes.append(a, .{ .file = t, .scope = app_scope });
    for (nodes.items) |n| try seen.put(a, n.file, {});

    var out: std.ArrayList(u8) = .empty;
    var errors: u32 = 0;
    var next: usize = 0;
    while (next < nodes.items.len) : (next += 1) {
        const node = nodes.items[next];
        const src = try readFrom(a, io, app_dir, node.file) orelse continue;
        var d: diagm.Diag = .{ .gpa = a, .file = try portsm.shownPath(a, app_dir, node.file), .src = src };
        for (try declsOf(a, src, langOf(node.file))) |decl| {
            const what = if (decl.name) |n| try std.fmt.allocPrint(a, "`{s}`", .{n}) else try std.fmt.allocPrint(a, "`Js.{s}`", .{decl.func});
            if (d.report(decl.at, "JS EFFECT PLATFORM", "{s} is a JS effect, and {s} has no JS. {s}", .{ what, platform, try chainText(a, app_dir, nodes.items, next) }) == error.OutOfMemory) return error.OutOfMemory;
        }
        try out.appendSlice(a, d.out.items);
        errors += d.errors;
        for (try importsOf(a, src, langOf(node.file))) |x| {
            var target = try resolve(a, io, app_dir, node, x.name) orelse continue;
            if ((try seen.getOrPut(a, target.file)).found_existing) continue;
            target.from = .{ .node = next, .line = diagm.lineCol(src, x.at).line };
            try nodes.append(a, target);
        }
    }
    return .{ .text = out.items, .errors = errors };
}

/// How the app gets to the module of `nodes[k]`, and what to do.
fn chainText(a: Allocator, app_dir: []const u8, nodes: []const Node, k: usize) ![]const u8 {
    var node = nodes[k];
    if (node.from == null) return "Declare it only in the web app's code.";
    const first = std.fs.path.stem(node.file);
    var o: std.ArrayList(u8) = .empty;
    while (node.from) |from| {
        const by = nodes[from.node];
        const where = try portsm.shownPath(a, app_dir, by.file);
        if (o.items.len == 0) {
            try o.print(a, "{s} is imported by {s}:{d}", .{ first, where, from.line });
        } else try o.print(a, ", and {s} by {s}:{d}", .{ std.fs.path.stem(node.file), where, from.line });
        node = by;
    }
    try o.print(a, ". Import {s} only in the web app's code.", .{first});
    return o.items;
}

fn readFrom(a: Allocator, io: Io, app_dir: []const u8, file: []const u8) !?[]const u8 {
    return Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ app_dir, file }), a, .limited(64 << 20)) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        else => null,
    };
}

/// The module `name` (`Import.name`) that the file of `node` imports; null: it is no file of this
/// app or of a local package.
fn resolve(a: Allocator, io: Io, app_dir: []const u8, node: Node, name: []const u8) !?Node {
    if (std.mem.indexOfScalar(u8, name, '/')) |slash| {
        const dir, const path = if (slash == 0) .{ node.scope.dir, name[1..] } else .{ std.fs.path.dirname(node.file) orelse "", name };
        return .{ .file = try moduleFile(a, io, app_dir, dir, path) orelse return null, .scope = node.scope };
    }
    if (std.mem.indexOfScalar(u8, name, '.')) |dot| if (locationOf(node.scope.header, name[0..dot])) |loc| {
        if (runnerm.isUrl(loc)) return null;
        const main = try std.fs.path.resolveAlloc(a, &.{ node.scope.dir, loc });
        const header = try readFrom(a, io, app_dir, main) orelse return null;
        const dir = std.fs.path.dirname(main) orelse "";
        const file = try moduleFile(a, io, app_dir, dir, name[dot + 1 ..]) orelse return null;
        return .{ .file = file, .scope = .{ .dir = dir, .header = header } };
    };
    for ([_][]const u8{ std.fs.path.dirname(node.file) orelse "", node.scope.dir }) |dir| {
        if (try moduleFile(a, io, app_dir, dir, name)) |file| return .{ .file = file, .scope = node.scope };
    }
    return null;
}

/// The `.roc` file of the module `name` in `dir`, when there is one.
fn moduleFile(a: Allocator, io: Io, app_dir: []const u8, dir: []const u8, name: []const u8) !?[]const u8 {
    const path = try a.dupe(u8, name);
    if (std.mem.indexOfScalar(u8, name, '/') == null) std.mem.replaceScalar(u8, path, '.', '/');
    const file = try std.fs.path.resolveAlloc(a, &.{ dir, try std.mem.concat(a, u8, &.{ path, ".roc" }) });
    Io.Dir.cwd().access(io, try std.fs.path.join(a, &.{ app_dir, file }), .{}) catch return null;
    return file;
}

/// The location of the package `alias` in the header of `src`: `alias: "loc"`, or
/// `alias: platform "loc"`.
fn locationOf(src: []const u8, alias: []const u8) ?[]const u8 {
    var i: usize = 0;
    while (std.mem.indexOfPos(u8, src, i, alias)) |at| {
        i = at + alias.len;
        if (at > 0 and portsm.isWord(src[at - 1])) continue;
        var j = portsm.skipBlanks(src, i);
        if (j >= src.len or src[j] != ':') continue;
        j = portsm.skipBlanks(src, j + 1);
        if (std.mem.startsWith(u8, src[j..], "platform ")) j = portsm.skipBlanks(src, j + "platform ".len);
        if (j >= src.len or src[j] != '"') continue;
        const end = std.mem.indexOfScalarPos(u8, src, j + 1, '"') orelse return null;
        return src[j + 1 .. end];
    }
    return null;
}

// ---- tests ----

const testing = std.testing;

const roc_header = "import core.Js\n\n";

const Fixture = struct {
    tmp: testing.TmpDir,
    a: Allocator,
    dir: []const u8,

    fn init(a: Allocator) !Fixture {
        const tmp = testing.tmpDir(.{});
        return .{ .tmp = tmp, .a = a, .dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path}) };
    }

    fn write(f: *Fixture, path: []const u8, data: []const u8) !void {
        if (std.fs.path.dirname(path)) |dir| try f.tmp.dir.createDirPath(testing.io, dir);
        try f.tmp.dir.writeFile(testing.io, .{ .sub_path = path, .data = data });
    }

    fn checked(f: *Fixture) !Said {
        return check(f.a, testing.io, f.dir, "dist", "app");
    }
};

fn has(text: []const u8, part: []const u8) !void {
    testing.expect(std.mem.indexOf(u8, text, part) != null) catch |e| {
        std.debug.print("`{s}` not in:\n{s}\n", .{ part, text });
        return e;
    };
}

test "jsfx: literals of .roc files and <script> blocks; comments, strings and markup have none" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const roc = roc_header ++
        \\# x = Js.call("No.comment")
        \\x = "Js.call(\"No.text\")"
        \\text = Js.call("Pdf.text")
        \\moves = Js.events( # the name
        \\    "Maps.moves")
        \\y = MyJs.call("No.other")
        \\z = Js.call(name)
    ;
    var got: std.ArrayList(u8) = .empty;
    for (try declsOf(a, roc, .roc)) |d| try got.print(a, "{s}:{s} ", .{ d.func, d.name orelse "?" });
    try testing.expectEqualStrings("call:Pdf.text events:Maps.moves call:? ", got.items);
    const template = "<p>Js.call(\"No.markup\")</p>\n<script lang=\"roc\">\nimport core.Js as J\nping = J.call(\"Page.ping\")\n</script>\n";
    const decls = try declsOf(a, template, .template);
    try testing.expectEqual(1, decls.len);
    try testing.expectEqualStrings("Page.ping", decls[0].name.?);
    // No import of core `Js`: its own module of that name is not an effect.
    try testing.expectEqual(0, (try declsOf(a, "x = Js.call(\"A.b\")\n", .roc)).len);
}

test "jsfx: NAME, FILE with the line, EXPORT with the list; each export form; the module list" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = try .init(a);
    defer f.tmp.cleanup();
    try f.write("app.roc", "app [main] {}\n");
    try f.write("Pdf.roc", roc_header ++
        \\a = Js.call("Pdf.plain")
        \\b = Js.call("Pdf.later")
        \\c = Js.call("Pdf.arrow")
        \\d = Js.call("Pdf.alias")
        \\e = Js.call("Pdf.gone")
        \\f = Js.call(name)
        \\g = Js.call("Pdf")
        \\h = Js.call("Lost.x")
        \\
    );
    try f.write("Pdf.js", "export function plain() {}\nexport async function later() {}\nexport const arrow = () => {};\nconst n = 1;\nexport { n as alias };\n// export function gone() {}\n");
    try f.write("sub/Page.boink", "<script lang=\"roc\">\nimport core.Js\np = Js.call(\"Page.ping\")\n</script>\n<p></p>\n");
    try f.write("sub/Page.js", "export function ping() {}\n");

    const said = try f.checked();
    try testing.expectEqual(4, said.errors);
    try has(said.text, "── ● JS EFFECT EXPORT ── .zig-cache/tmp/");
    try has(said.text, "Pdf.js has no `export function gone` (for `Js.call(\"Pdf.gone\")`). Exports: plain, later, arrow, alias.");
    try has(said.text, "Pdf.roc:7:5");
    try has(said.text, "`Js.call(name)`: write the name as a literal \"Module.export\"");
    try has(said.text, "`Js.call(\"Pdf\")`: write the name");
    try has(said.text, "Pdf.roc:10:5");
    try has(said.text, "`Js.call(\"Lost.x\")`: there is no Lost.js or Lost.ts beside Pdf.roc.");
    try testing.expectEqual(2, said.modules.len);
    try testing.expectEqualStrings("Page", said.modules[0].id);
    try testing.expectEqualStrings("sub/Page.js", said.modules[0].file);
    try testing.expectEqualStrings("Pdf", said.modules[1].id);
}

test "jsfx: a module name with two files; a `.ts` file; `export *` hides no export" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = try .init(a);
    defer f.tmp.cleanup();
    try f.write("app.roc", "app [main] {}\n");
    try f.write("A.roc", roc_header ++ "a = Js.call(\"M.one\")\n");
    try f.write("M.ts", "export function one(x: number): void {}\n");
    try f.write("sub/B.roc", roc_header ++ "a = Js.call(\"M.two\")\n");
    try f.write("sub/M.js", "export * from './x.js';\n");
    try f.write("Star.roc", roc_header ++ "a = Js.call(\"Star.far\")\n");
    try f.write("Star.js", "export * from './x.js';\n");
    const said = try f.checked();
    try testing.expectEqual(1, said.errors);
    try has(said.text, "`M` names two files: M.ts and sub/M.js.");
}

test "jsfx: BUILTIN warns, not with boink-allow; export default warns" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = try .init(a);
    defer f.tmp.cleanup();
    try f.write("app.roc", "app [main] {}\n");
    try f.write("Pdf.roc", roc_header ++ "t = Js.call(\"Pdf.fetch\")\n");
    try f.write("Pdf.js",
        \\export async function fetch(x) { await window.fetch(x); }
        \\await fetch(y); // boink-allow: fetch
        \\sdk.fetch(z);
        \\// fetch(no)
        \\const t = 'localStorage';
        \\await navigator.clipboard.readText();
        \\navigator.mediaDevices.getUserMedia({});
        \\export default 1;
        \\
    );
    const said = try f.checked();
    try testing.expectEqual(0, said.errors);
    try has(said.text, "Pdf.js:1 uses `fetch`: use core `Http`");
    try has(said.text, "Pdf.js:6 uses `navigator.clipboard`: use core `Clipboard`");
    try has(said.text, "Pdf.js:7 uses `getUserMedia`");
    try has(said.text, "── ○ JS EFFECT DEFAULT ──");
    try has(said.text, "is the JS of Pdf.roc: its default export is not used.");
    try testing.expectEqual(3, std.mem.count(u8, said.text, "JS EFFECT BUILTIN"));
}

test "jsfx platform: the closure follows local and package imports and names the chain" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = try .init(a);
    defer f.tmp.cleanup();
    try f.write("app/app.roc", "app [main] {\n    pf: platform \"../pf/main.roc\",\n    lib: \"../lib/main.roc\",\n}\nimport Util\n");
    try f.write("app/Util.roc", "Util :: [].{}\nimport lib.Geo\n");
    try f.write("app/Page.boink", "<script lang=\"roc\">\nimport Util\n</script>\n");
    try f.write("app/Unused.roc", roc_header ++ "a = Js.call(\"Unused.x\")\n");
    try f.write("lib/main.roc", "package [Geo] {}\n");
    try f.write("lib/Geo.roc", "Geo :: [].{}\nimport Maps\n");
    try f.write("lib/Maps.roc", roc_header ++ "a = Js.call(\"Maps.find\")\n");
    try f.write("pf/main.roc", "platform \"\" requires {} {}\n");
    // A template is a root: its own declaration has no chain.
    try f.write("app/Root.boink", "<script lang=\"roc\">\nimport core.Js\nr = Js.call(\"Root.go\")\n</script>\n");

    const dir = try std.fs.path.join(a, &.{ f.dir, "app" });
    const said = try platformCheck(a, testing.io, dir, "app.roc", "dist", "dvui");
    try testing.expectEqual(2, said.errors);
    try has(said.text, "── ● JS EFFECT PLATFORM ──");
    try has(said.text, "`Maps.find` is a JS effect, and dvui has no JS. Maps is imported by ");
    try has(said.text, "lib/Geo.roc:2, and Geo by ");
    try has(said.text, "Util.roc:2, and Util by ");
    try has(said.text, "app.roc:5. Import Maps only in the web app's code.");
    try has(said.text, "`Root.go` is a JS effect, and dvui has no JS. Declare it only in the web app's code.");
    try testing.expect(std.mem.indexOf(u8, said.text, "Unused") == null);
}

test "jsfx: the copy of a package has its key before each name; an app name stays" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = roc_header ++
        \\# Js.call("Maps.comment")
        \\x = "Maps.text"
        \\a = Js.call("Maps.find")
        \\b = Js.events( "Maps.moves")
        \\c = Js.call("bad")
        \\
    ;
    try testing.expectEqualStrings(roc_header ++
        \\# Js.call("Maps.comment")
        \\x = "Maps.text"
        \\a = Js.call("maps/ui/Maps.find")
        \\b = Js.events( "maps/ui/Maps.moves")
        \\c = Js.call("bad")
        \\
    , try prefixNames(a, src, "maps/ui"));
}

test "jsfx: a copied package is a source with its key; its files are in the copy and its messages in the package" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = try .init(a);
    defer f.tmp.cleanup();
    const cwd = try std.process.currentPathAlloc(testing.io, a);
    // The package is inside the app directory, and it is not a second module `Maps` of the app.
    try f.write("maps/Maps.roc", roc_header ++ "a = Js.call(\"Maps.find\")\nb = Js.call(\"Maps.lost\")\n");
    try f.write("maps/Maps.js", "export function find() {}\n");
    try f.write(".boink/app/_pkg/maps/boink-from", try std.fs.path.resolveAlloc(a, &.{ cwd, f.dir, "maps" }));
    try f.write("Maps.roc", roc_header ++ "a = Js.call(\"Maps.go\")\n");
    try f.write("Maps.js", "export function go() {}\n");
    try testing.expect(try isCopiedPackage(a, testing.io, try std.fs.path.join(a, &.{ f.dir, "maps" }), "main.roc"));

    const said = try f.checked();
    try testing.expectEqual(1, said.errors);
    try has(said.text, "maps/Maps.js has no `export function lost`");
    try has(said.text, "maps/Maps.roc:4:5");
    try testing.expectEqual(2, said.modules.len);
    try testing.expectEqualStrings("Maps.js", said.modules[0].file);
    try testing.expectEqualStrings("maps/Maps", said.modules[1].id);
    try testing.expectEqualStrings(".boink/app/_pkg/maps/Maps.js", said.modules[1].file);
}

test "jsfx: modules in a directory of the app and of a package" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = try .init(a);
    defer f.tmp.cleanup();
    const cwd = try std.process.currentPathAlloc(testing.io, a);
    try f.write("app/app.roc", "app [main] {\n    pf: platform \"../pf/main.roc\",\n    maps: \"../maps/main.roc\",\n}\nimport maps.Api\nimport /lib/services/Pdf\n");
    try f.write("app/lib/services/Pdf.roc", roc_header ++ "a = Js.call(\"Pdf.text\")\n");
    try f.write("app/lib/services/Pdf.js", "export function text() {}\n");
    try f.write("maps/main.roc", "package [Api] {}\n");
    try f.write("maps/Api.roc", "import ./services/Maps\n");
    try f.write("maps/services/Maps.roc", roc_header ++ "a = Js.call(\"Maps.find\")\n");
    try f.write("maps/services/Maps.js", "export function find() {}\n");
    const package = try std.fs.path.join(a, &.{ f.dir, "maps" });
    try testing.expect(try isCopiedPackage(a, testing.io, package, "main.roc"));
    try f.write("app/.boink/app/_pkg/maps/boink-from", try std.fs.path.resolveAlloc(a, &.{ cwd, package }));
    try f.write("app/.boink/app/_pkg/maps/" ++ importsm.record_name, "file services/Maps.roc\nmissing Lost\nold services/Old\n");

    const dir = try std.fs.path.join(a, &.{ f.dir, "app" });
    const said = try check(a, testing.io, dir, "dist", "app");
    try testing.expectEqualStrings("", said.text);
    try testing.expectEqual(2, said.modules.len);
    try testing.expectEqualStrings("Pdf", said.modules[0].id);
    try testing.expectEqualStrings("lib/services/Pdf.js", said.modules[0].file);
    try testing.expectEqualStrings("maps/Maps", said.modules[1].id);
    try testing.expectEqualStrings(".boink/app/_pkg/maps/services/Maps.js", said.modules[1].file);

    const other = try platformCheck(a, testing.io, dir, "app.roc", "dist", "dvui");
    try testing.expectEqual(2, other.errors);
    try has(other.text, "`Pdf.text` is a JS effect, and dvui has no JS. Pdf is imported by ");
    try has(other.text, "`Maps.find` is a JS effect, and dvui has no JS. Maps is imported by ");
}
