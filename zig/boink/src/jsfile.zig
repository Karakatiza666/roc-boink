//! A `.js` or `.ts` file beside the templates as a component (docs/TEMPLATES_DESIGN.md "JavaScript components").
//! `import Chart` and `<Chart>` find `Chart.js`, and `import /lib/ui/Chart` finds `lib/ui/Chart.js`
//! (imports.zig). Its default export says what it wraps: a function starts a
//! library, and a text names a web component.
//!
//! | In the template                               | After `lower`                                            |
//! |-----------------------------------------------|----------------------------------------------------------|
//! | `<Switch bind:checked={dark}>`                | `<sl-switch data-js="..." bind:checked={dark}>`          |
//! | `<Chart points={points} bind:picked={picked}>` | `<boink-js data-js="..." props={{ points, picked }} onjs>` |
//! | `<Geo onfailed={\|m\| ...}>`                    | `<boink-js data-js="..." onjs-failed={\|m\| ...}>`       |
//!
//! `lower` works after the load pass and writes into the same tail (`loads.zig`), so the generator reads one text.
//! The value of `data-js` (`mark`) is also in the wasm: by it site.zig finds the files that an app uses.
const std = @import("std");
const lex = @import("lex.zig");
const parse = @import("parse.zig");
const diagm = @import("diag.zig");
const jsstrip = @import("jsstrip.zig");
const schemam = @import("schema.zig");
const scopem = @import("scope.zig");
const gen = @import("gen.zig");
const importsm = @import("imports.zig");
const nearm = @import("near.zig");
const sortm = @import("sort.zig");
const Allocator = std.mem.Allocator;
const Span = parse.Span;
const E = error{ Reported, OutOfMemory };
const eql = std.mem.eql;

/// The element that a function component gets (js.js defines it).
pub const host_tag = "boink-js";

// ---- the files of the app and of packages ----
//
// A component file has the mark `boink:js/<path>.js`, and `Card.css` beside `Card.boink`, the stylesheet
// of that component, has the mark `boink:css/<path>.css`. On the web an element of the component has the
// mark, so it is in the wasm (or in an exported page) of an app that uses the component: by it site.zig
// finds the files.
//
// The path is the key of the file (imports.zig), and for a package its place in the copy of the app comes
// first. No import can name `_pkg`, so a package and a directory of the app never have one path. The
// package's files are in its copy, because esbuild reads only files inside the app directory.
//
// | File of        | From the app directory                       | Path (`markPath`)          | Name in a site (`flatName`)       |
// |----------------|----------------------------------------------|----------------------------|-----------------------------------|
// | the app        | `lib/ui/Chart.js`                            | `lib/ui/Chart`             | `lib-ui-Chart.<hash>.js`          |
// | `charts`       | `.boink/app/_pkg/charts/Chart.js`            | `_pkg/charts/Chart`        | `_pkg-charts-Chart.<hash>.js`     |
// | `ui` of it     | `.boink/app/_pkg/charts/_pkg/ui/Chart.js`    | `_pkg/charts/_pkg/ui/Chart` | `_pkg-charts-_pkg-ui-Chart.<hash>.js` |

/// The directory of the packages in a copy. No import can name a directory that starts with `_`, so no
/// module of the app is in it.
pub const packages_dir = "_pkg";

/// The files that a mark names.
pub const Marked = enum {
    js,
    css,

    fn start(m: Marked) []const u8 {
        return switch (m) {
            inline else => |x| "boink:" ++ @tagName(x) ++ "/",
        };
    }

    fn end(m: Marked) []const u8 {
        return switch (m) {
            inline else => |x| "." ++ @tagName(x),
        };
    }
};

/// The mark of the file with this path (`markPath`): the value of `data-js` or `data-css`.
pub fn mark(a: Allocator, kind: Marked, path: []const u8) ![]const u8 {
    return std.mem.concat(a, u8, &.{ kind.start(), path, kind.end() });
}

/// The path of the module `key` of the package `package` (`charts`, or `charts/ui` for the package `ui`
/// of `charts`; empty for the app).
pub fn markPath(a: Allocator, package: []const u8, key: []const u8) ![]const u8 {
    if (package.len == 0) return key;
    var o: std.ArrayList(u8) = .empty;
    var names = std.mem.splitScalar(u8, package, '/');
    while (names.next()) |name| try o.print(a, packages_dir ++ "/{s}/", .{name});
    try o.appendSlice(a, key);
    return o.items;
}

/// The directory of a package's copy, from the app directory. Empty for the app.
pub fn copyDir(a: Allocator, stage: []const u8, package: []const u8) ![]const u8 {
    if (package.len == 0) return "";
    const path = try markPath(a, package, "");
    return std.fmt.allocPrint(a, ".boink/{s}/{s}", .{ stage, path[0 .. path.len - 1] });
}

/// The file with the path `path` (`markPath`) and the extension `ext`, from the app directory.
pub fn fileOf(a: Allocator, stage: []const u8, path: []const u8, ext: []const u8) ![]const u8 {
    if (splitPath(path).depth == 0) return std.mem.concat(a, u8, &.{ path, ext });
    return std.mem.concat(a, u8, &.{ ".boink/", stage, "/", path, ext });
}

/// The path of `file`, which is from the app directory: `fileOf` the other way, with the extension.
fn pathOf(file: []const u8) []const u8 {
    const work = ".boink/";
    if (!std.mem.startsWith(u8, file, work)) return file;
    const slash = std.mem.indexOfScalarPos(u8, file, work.len, '/') orelse return file;
    return file[slash + 1 ..];
}

/// The packages at the start of a path: how many, and what comes after them.
const Split = struct { depth: usize, rest: []const u8 };

fn splitPath(path: []const u8) Split {
    var s: Split = .{ .depth = 0, .rest = path };
    while (std.mem.startsWith(u8, s.rest, packages_dir ++ "/")) : (s.depth += 1) {
        const name = packages_dir.len + 1;
        const slash = std.mem.indexOfScalarPos(u8, s.rest, name, '/') orelse break;
        s.rest = s.rest[slash + 1 ..];
    }
    return s;
}

/// How many packages the path `path` goes through; 0 for a file of the app.
pub fn depthOf(path: []const u8) usize {
    return splitPath(path).depth;
}

/// The package (`charts/ui`) whose copy holds `file` (from the app directory); null for a file of the app.
pub fn packageOf(a: Allocator, file: []const u8) !?[]const u8 {
    const path = pathOf(file);
    const s = splitPath(path);
    if (s.depth == 0) return null;
    const dirs = path[0 .. path.len - s.rest.len - 1];
    return try std.mem.replaceOwned(u8, a, dirs[packages_dir.len + 1 ..], "/" ++ packages_dir ++ "/", "/");
}

/// The paths of the marks in `texts`, sorted, each one time. A text of the app can look like a mark, so
/// a path can have no file. It is always the path of a file of the app or of a package.
pub fn marked(a: Allocator, kind: Marked, texts: []const []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (texts) |text| {
        var at: usize = 0;
        next: while (std.mem.indexOfPos(u8, text, at, kind.start())) |start| {
            at = start + kind.start().len;
            const end = std.mem.indexOfPos(u8, text, at, kind.end()) orelse break;
            const path = text[at..end];
            const rooted = try std.mem.concat(a, u8, &.{ "/", splitPath(path).rest });
            const im: importsm.Import = .{ .at = 0, .form = .rooted, .path = rooted, .name = "" };
            if (try importsm.targetOf(a, "", im) != .key) continue;
            for (out.items) |x| if (eql(u8, x, path)) continue :next;
            try out.append(a, path);
        }
    }
    sortm.texts(out.items);
    return out.items;
}

/// The path of `file` (from the app directory) as one name with no extension: `lib-ui-Chart` of
/// `lib/ui/Chart.js` when `sep` is `-`. A part of a path has no `-` and no `$`, so two files never get
/// one name.
pub fn flatName(a: Allocator, file: []const u8, sep: u8) ![]const u8 {
    const path = pathOf(file);
    const name = try a.dupe(u8, path[0 .. path.len - std.fs.path.extension(path).len]);
    std.mem.replaceScalar(u8, name, '/', sep);
    return name;
}

/// A component stylesheet of a build, which `boink dev` watches (dev.zig).
pub const Sheet = struct {
    /// From the app directory: the file that the site takes (`Card.css`, or the one of a package copy).
    copy: []const u8,
    /// The file that the author edits.
    source: []const u8,
};

/// The directory of the effect modules (jsfx.zig) below `_boink/`, or below `_boink/js/` of
/// `boink dev`. There the names of packages are directories too.
pub fn fxDir(dev: bool) []const u8 {
    return if (dev) "fx-modules" else "fx";
}

/// The extensions of a component file.
pub const extensions = [_][]const u8{ ".js", ".ts" };

/// `file` is the name of a component file: `Chart.js` or `Chart.ts`. Gives `Chart`.
pub fn componentName(file: []const u8) ?[]const u8 {
    if (!std.mem.endsWith(u8, file, ".js") and !std.mem.endsWith(u8, file, ".ts")) return null;
    const name = file[0 .. file.len - ".js".len];
    if (name.len == 0 or !std.ascii.isUpper(name[0])) return null;
    for (name) |c| if (!std.ascii.isAlphanumeric(c)) return null;
    return name;
}

/// The files that a template can import.
pub const Files = struct {
    a: Allocator,
    io: std.Io,
    /// The root of the imports (imports.zig).
    dir: []const u8,
    /// The key of the template. When empty, the template is in `dir`.
    from: []const u8 = "",
    /// The package whose templates these are (`charts`, `charts/ui`); empty for the app.
    package: []const u8 = "",
    /// The directory of the package's copy, from the app directory (`copyDir`); empty for the app.
    copy_dir: []const u8 = "",
    /// Gets the path (from the app directory) of each component file that a template uses. `boink
    /// check` bundles them.
    used: ?*std.ArrayList([]const u8) = null,
    /// Gets the stylesheet of the template, if it has one.
    sheets: ?*std.ArrayList(Sheet) = null,

    /// The templates are a package's: by the build, or by the `main.roc` beside them.
    fn inPackage(f: Files) bool {
        if (f.package.len > 0) return true;
        const main = f.read("main", ".roc") orelse return false;
        return nearm.isPackage(main);
    }

    fn read(f: Files, key: []const u8, ext: []const u8) ?[]const u8 {
        const path = std.fmt.allocPrint(f.a, "{s}/{s}{s}", .{ f.dir, key, ext }) catch return null;
        return std.Io.Dir.cwd().readFileAlloc(f.io, path, f.a, .limited(16 << 20)) catch null;
    }

    fn has(f: Files, key: []const u8, ext: []const u8) bool {
        const path = std.fmt.allocPrint(f.a, "{s}/{s}{s}", .{ f.dir, key, ext }) catch return false;
        std.Io.Dir.cwd().access(f.io, path, .{}) catch return false;
        return true;
    }
};

// ---- the file ----

pub const Kind = union(enum) {
    /// `export default (node, props, send) => ...`, or a value that only the browser can tell.
    function,
    /// `export default 'sl-switch';`
    element: []const u8,
    /// The file is no component: the title and the message.
    bad: struct { title: []const u8, why: []const u8 },
};

const no_default = "A component file has `export default` with a function `(node, props, send) => ({{ update, destroy }})`, or with the name of a web component as a text: `export default 'my-switch';`.";

/// What the text of the component file `file` (`Chart.js`) is. boink does not run it.
pub fn kindOf(a: Allocator, file: []const u8, text: []const u8) error{OutOfMemory}!Kind {
    var why: []const u8 = "";
    const toks = code(a, text, &why) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Strip => return lineKind(text),
    };
    const at = defaultAt(toks) orelse {
        if (exportsDefault(toks)) return .function;
        return .{ .bad = .{ .title = "JS DEFAULT", .why = try std.fmt.allocPrint(a, "`{s}` has no default export. " ++ no_default, .{file}) } };
    };
    if (at >= toks.len) return .function;
    const v = toks[at];
    const is_value = v.type == .num or (v.type == .punct and (eql(u8, v.value, "{") or eql(u8, v.value, "["))) or
        (v.type == .name and (eql(u8, v.value, "class") or eql(u8, v.value, "null") or eql(u8, v.value, "true") or eql(u8, v.value, "false")));
    if (is_value) return .{ .bad = .{ .title = "JS DEFAULT", .why = try std.fmt.allocPrint(a, "The default export of `{s}` is no function and no text. {s}" ++ no_default, .{ file, if (eql(u8, v.value, "class")) "Define the class with `customElements.define('my-switch', MySwitch)` and export its name. " else "" }) } };
    if (v.type != .str) return .function;
    // More code after the text: only the browser knows the value.
    if (at + 1 < toks.len and !eql(u8, toks[at + 1].value, ";") and std.mem.indexOfScalar(u8, text[v.start + v.value.len .. toks[at + 1].start], '\n') == null) return .function;
    const tag = v.value[1 .. v.value.len - 1];
    if (!isTag(tag)) return .{ .bad = .{ .title = "JS DEFAULT", .why = try std.fmt.allocPrint(a, "`{s}` exports the text `{s}`, which is no name of a web component: a name has small letters and a hyphen, as `sl-switch`.", .{ file, tag }) } };
    return .{ .element = tag };
}

fn isTag(tag: []const u8) bool {
    for (tag) |c| if (!(std.ascii.isLower(c) or std.ascii.isDigit(c) or c == '-' or c == '_' or c == '.')) return false;
    return schemam.isCustomTag(tag);
}

/// The tokens of `text` without its comments.
pub fn code(a: Allocator, text: []const u8, why: *[]const u8) jsstrip.Error![]const jsstrip.Token {
    if (!std.unicode.utf8ValidateSlice(text)) {
        why.* = "the file is not UTF-8";
        return error.Strip;
    }
    var out: std.ArrayList(jsstrip.Token) = .empty;
    for (try jsstrip.tokenize(a, text, why)) |t| if (t.type != .comment) try out.append(a, t);
    return out.items;
}

/// `kindOf` of a file whose text the tokenizer cannot tell: by its lines.
fn lineKind(text: []const u8) Kind {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |l| {
        const t = std.mem.trimEnd(u8, l, " \t\r;");
        const head = "export default ";
        if (!std.mem.startsWith(u8, t, head) or t.len < head.len + 2) continue;
        const v = t[head.len..];
        if ((v[0] == '\'' or v[0] == '"') and v[v.len - 1] == v[0] and isTag(v[1 .. v.len - 1])) return .{ .element = v[1 .. v.len - 1] };
    }
    return .function;
}

/// How many brackets token `t` opens (1), closes (-1), or both or none (0).
pub fn step(t: jsstrip.Token) i8 {
    if (t.type == .template) {
        const closes: i8 = if (t.value[0] == '}') -1 else 0;
        return closes + @as(i8, if (std.mem.endsWith(u8, t.value, "${")) 1 else 0);
    }
    if (t.type != .punct or t.value.len != 1) return 0;
    return switch (t.value[0]) {
        '(', '[', '{' => 1,
        ')', ']', '}' => -1,
        else => 0,
    };
}

pub fn is(toks: []const jsstrip.Token, k: usize, text: []const u8) bool {
    return k < toks.len and toks[k].type != .str and eql(u8, toks[k].value, text);
}

/// The token after `export default`; `toks.len` when the file ends there.
fn defaultAt(toks: []const jsstrip.Token) ?usize {
    var depth: i32 = 0;
    for (toks, 0..) |t, k| {
        if (depth == 0 and is(toks, k, "export") and is(toks, k + 1, "default")) return k + 2;
        depth += step(t);
    }
    return null;
}

/// `export default`, or an export list with `default`.
pub fn hasDefault(toks: []const jsstrip.Token) bool {
    return defaultAt(toks) != null or exportsDefault(toks);
}

/// `export { chart as default }`, or `export { default } from` another file.
fn exportsDefault(toks: []const jsstrip.Token) bool {
    var depth: i32 = 0;
    for (toks, 0..) |t, k| {
        if (depth == 0 and is(toks, k, "export") and is(toks, k + 1, "{")) {
            var j = k + 2;
            while (j < toks.len and !is(toks, j, "}")) : (j += 1) if (is(toks, j, "default") and !is(toks, j + 1, "as")) return true;
        }
        depth += step(t);
    }
    return false;
}

/// Whether esbuild must read the component file: it is TypeScript, or it imports a file or a package.
pub fn needsBundle(a: Allocator, file: []const u8, text: []const u8) !bool {
    if (std.mem.endsWith(u8, file, ".ts")) return true;
    var why: []const u8 = "";
    const toks = code(a, text, &why) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        // esbuild can read what this tokenizer cannot.
        error.Strip => return std.mem.indexOf(u8, text, "import") != null or std.mem.indexOf(u8, text, " from ") != null,
    };
    return importsFile(toks);
}

fn importsFile(toks: []const jsstrip.Token) bool {
    for (0..toks.len) |k| {
        const loads = is(toks, k, "import") and !(k > 0 and is(toks, k - 1, "."));
        if (!loads and !is(toks, k, "export")) continue;
        if (loads and k + 1 < toks.len and toks[k + 1].type == .str) return true;
        if (loads and is(toks, k + 1, "(")) return true;
        // `import a, { b } from 'x'`, `export * from 'x'`.
        var j = k + 1;
        while (j + 1 < toks.len and toks[j].type != .str and !is(toks, j, ";") and !is(toks, j, "(") and !is(toks, j, "=")) : (j += 1)
            if (is(toks, j, "from") and toks[j + 1].type == .str) return true;
    }
    return false;
}

/// The component file as the body of a function that returns `{ default }`, for the one script of
/// `Web.single`. Null: `why` tells what the file has that a function body cannot hold.
pub fn asBody(a: Allocator, text: []const u8, why: *[]const u8) !?[]const u8 {
    return moduleBody(a, text, &.{}, why);
}

/// `asBody` whose function returns the exports `named` too, and `default` only when the module has
/// one or `named` is empty.
pub fn moduleBody(a: Allocator, text: []const u8, named: []const []const u8, why: *[]const u8) !?[]const u8 {
    const toks = code(a, text, why) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Strip => return null,
    };
    var out: std.ArrayList(u8) = .empty;
    var from: usize = 0;
    var depth: i32 = 0;
    var result: []const u8 = "boink_default";
    var has_default = false;
    for (toks, 0..) |t, k| {
        defer depth += step(t);
        if (depth != 0 or !is(toks, k, "export")) continue;
        if (k + 1 >= toks.len or is(toks, k + 1, "{") or is(toks, k + 1, "*")) {
            why.* = "it has an export list, and only `export` before a declaration and `export default` can be in one file";
            return null;
        }
        try out.appendSlice(a, text[from..t.start]);
        from = toks[k + 1].start;
        if (!is(toks, k + 1, "default")) continue;
        has_default = true;
        // A declaration keeps its place (it is hoisted), and gets a name when it has none.
        var j = k + 2;
        if (is(toks, j, "async") and is(toks, j + 1, "function")) j += 1;
        if (!is(toks, j, "function") and !is(toks, j, "class")) {
            try out.appendSlice(a, "const boink_default =");
            from += "default".len;
            continue;
        }
        from = toks[k + 2].start;
        if (is(toks, j + 1, "*")) j += 1;
        if (j + 1 < toks.len and toks[j + 1].type == .name and !is(toks, j + 1, "extends")) {
            result = toks[j + 1].value;
        } else {
            const end = toks[j].start + toks[j].value.len;
            try out.print(a, "{s} boink_default", .{text[from..end]});
            from = end;
        }
    }
    try out.appendSlice(a, text[from..]);
    try out.appendSlice(a, "\nreturn { ");
    for (named) |n| try out.print(a, "{s}, ", .{n});
    if (has_default or named.len == 0) try out.print(a, "default: {s} ", .{result});
    try out.appendSlice(a, "};\n");
    return out.items;
}

// ---- the template ----

pub const In = struct {
    a: Allocator,
    diag: *diagm.Diag,
    src: []const u8,
    file: *parse.File,
    files: Files,
    schema: *const schemam.Schema,
    /// The module name of the template: `Card` of `Card.boink`.
    module: []const u8 = "",
};

/// The import statement `src[at..end]`. `file` is the path from the root.
const Import = struct { name: []const u8, at: u32, end: u32, key: []const u8, file: []const u8, text: []const u8, used: bool = false, kind: ?Kind = null };

const P = struct {
    in: In,
    a: Allocator,
    out: std.ArrayList(u8),
    imports: []Import,
    /// The names that the imports of the template give (imports.zig).
    binds: []const importsm.Binding,

    fn fail(p: *P, at: usize, title: []const u8, comptime fmt: []const u8, args: anytype) E {
        return p.in.diag.report(at, title, fmt, args);
    }

    fn text(p: *P, s: Span) []const u8 {
        return p.out.items[s.start..s.end];
    }

    /// `t` at the end of the tail, told at the place `src` of the user.
    fn wrote(p: *P, src: u32, t: []const u8) E!Span {
        const at: u32 = @intCast(p.out.items.len);
        try p.in.diag.addTail(&p.out, src, t);
        return .{ .start = at, .end = @intCast(p.out.items.len) };
    }

    /// The user's text at `s`, at the end of the tail.
    fn copy(p: *P, s: Span) E!void {
        try p.in.diag.copyTail(&p.out, s.start, s.end);
    }

    /// The attribute `name="value"`.
    fn static(p: *P, at: u32, name: []const u8, value: []const u8) E!parse.Attr {
        const n = try p.wrote(at, name);
        try p.out.appendSlice(p.a, "=");
        const v = try p.wrote(at, value);
        try p.out.append(p.a, '\n');
        return .{ .name = n, .form = .plain, .prefix = "", .arg = n, .mods = &.{}, .value = .{ .text = v } };
    }

    /// Give the template's stylesheet, if it has one, its place in the DOM and in `Files.sheets`.
    fn stylesheet(p: *P) E!void {
        const f = p.in.files;
        const module = if (f.from.len > 0) f.from else p.in.module;
        // Only the web links a component stylesheet: the other targets ignore the file.
        if (!eql(u8, p.in.schema.name, "html") or !f.has(module, ".css")) return;
        if (!try p.markElements(p.in.file.nodes, try mark(p.a, .css, try markPath(p.a, f.package, module))))
            return p.in.diag.warn(0, "CSS UNUSED", "`{s}.css` is not linked: `{s}.boink` has no element of its own, only components. Put an element around them.", .{ module, module });
        const sheets = f.sheets orelse return;
        const file = try std.fmt.allocPrint(f.a, "{s}.css", .{module});
        const site_copy = if (f.copy_dir.len == 0) file else try std.fmt.allocPrint(f.a, "{s}/{s}", .{ f.copy_dir, file });
        for (sheets.items) |x| if (eql(u8, x.copy, site_copy)) return;
        try sheets.append(f.a, .{ .copy = site_copy, .source = try std.fs.path.resolve(f.a, &.{ f.dir, file }) });
    }

    /// `data-css` on each outermost element of `ns`, the content of components and of blocks too.
    /// False when there is none.
    fn markElements(p: *P, ns: []parse.Node, value: []const u8) E!bool {
        var found = false;
        for (ns) |*n| switch (n.*) {
            .element => |*el| {
                const tag = p.text(el.tag);
                if (eql(u8, tag, "boink:head")) continue;
                if (scopem.isComponentTag(tag) or std.mem.startsWith(u8, tag, "boink:")) {
                    if (try p.markElements(el.kids, value)) found = true;
                    continue;
                }
                const attr = try p.static(el.tag.start, "data-css", value);
                el.attrs = try std.mem.concat(p.a, parse.Attr, &.{ el.attrs, &.{attr} });
                found = true;
            },
            .if_ => |x| {
                for (x.arms) |arm| if (try p.markElements(arm.body, value)) {
                    found = true;
                };
                if (x.else_) |b| if (try p.markElements(b, value)) {
                    found = true;
                };
            },
            .each => |x| {
                if (try p.markElements(x.body, value)) found = true;
                if (x.else_) |b| if (try p.markElements(b, value)) {
                    found = true;
                };
            },
            .key => |x| if (try p.markElements(x.body, value)) {
                found = true;
            },
            .snippet => |x| if (try p.markElements(x.body, value)) {
                found = true;
            },
            .render => |x| if (x.fallback) |b| if (try p.markElements(b, value)) {
                found = true;
            },
            .await_ => |x| {
                if (try p.markElements(x.pending, value)) found = true;
                for ([_]?parse.AwaitPart{ x.then_, x.catch_ }) |part| if (part) |pt| if (try p.markElements(pt.body, value)) {
                    found = true;
                };
            },
            .match_ => |x| for (x.cases) |cs| if (try p.markElements(cs.body, value)) {
                found = true;
            },
            .text, .expr, .const_ => {},
        };
        return found;
    }

    fn nodes(p: *P, ns: []parse.Node) E![]parse.Node {
        var out: std.ArrayList(parse.Node) = .empty;
        for (ns) |*n| {
            switch (n.*) {
                .element => |*el| {
                    el.kids = try p.nodes(el.kids);
                    if (scopem.isComponentTag(p.text(el.tag))) if (try p.component(el)) |kids| {
                        try out.appendSlice(p.a, kids);
                        continue;
                    };
                },
                .if_ => |*x| {
                    for (x.arms) |*arm| arm.body = try p.nodes(arm.body);
                    if (x.else_) |b| x.else_ = try p.nodes(b);
                },
                .each => |*x| {
                    x.body = try p.nodes(x.body);
                    if (x.else_) |b| x.else_ = try p.nodes(b);
                },
                .key => |*x| x.body = try p.nodes(x.body),
                .snippet => |*x| x.body = try p.nodes(x.body),
                .render => |*x| if (x.fallback) |b| {
                    x.fallback = try p.nodes(b);
                },
                .match_ => |*x| for (x.cases) |*c| {
                    c.body = try p.nodes(c.body);
                },
                .await_ => |*x| {
                    x.pending = try p.nodes(x.pending);
                    if (x.then_) |*c| c.body = try p.nodes(c.body);
                    if (x.catch_) |*c| c.body = try p.nodes(c.body);
                },
                .text, .expr, .const_ => {},
            }
            try out.append(p.a, n.*);
        }
        return out.items;
    }

    /// Lower the use `el` when it is a component of a `.js` file. Gives the content between the tags on
    /// a platform that runs no JavaScript: it is there in place of the element.
    fn component(p: *P, el: *parse.Element) E!?[]parse.Node {
        const name = p.text(el.tag);
        const im = for (p.imports) |*x| {
            if (eql(u8, x.name, name)) break x;
        } else {
            const f = p.in.files;
            if (importsm.find(p.binds, name) != null) return null;
            const key = try importsm.inDir(p.a, importsm.dirOf(f.from), name);
            if (f.has(key, ".boink") or f.has(key, ".roc")) return null;
            for (extensions) |ext| if (f.has(key, ext))
                return p.fail(el.tag.start, "JS IMPORT", "`<{s}>` is the file `{s}{s}`. Add `import {s}` to the `<script>`.", .{ name, name, ext, name });
            return null;
        };
        im.used = true;
        if (im.kind == null) im.kind = try kindOf(p.a, im.file, im.text);
        if (im.kind.? == .bad) return p.fail(el.tag.start, im.kind.?.bad.title, "{s}", .{im.kind.?.bad.why});
        if (p.in.schema.custom_elements == null) {
            for (el.kids) |k| {
                if (k != .text or std.mem.trim(u8, p.text(k.text), " \t\r\n").len > 0) break;
            } else return p.fail(el.tag.start, "JS PLATFORM", "`<{s}>` is a JavaScript component, and only the web runs JavaScript. Write content between its tags for this platform.", .{name});
            try p.in.diag.warn(el.tag.start, "JS PLATFORM", "`<{s}>` is a JavaScript component, and only the web runs JavaScript: this platform shows the content between its tags.", .{name});
            return el.kids;
        }
        if (p.in.files.used) |used| {
            const path = if (p.in.files.copy_dir.len == 0) im.file else try std.fmt.allocPrint(p.in.files.a, "{s}/{s}", .{ p.in.files.copy_dir, im.file });
            for (used.items) |x| {
                if (eql(u8, x, path)) break;
            } else try used.append(p.in.files.a, path);
        }
        switch (im.kind.?) {
            .element => |tag| {
                const attr = try p.static(el.tag.start, "data-js", try mark(p.a, .js, try markPath(p.a, p.in.files.package, im.key)));
                el.tag = try p.wrote(el.tag.start, tag);
                try p.out.append(p.a, '\n');
                el.attrs = try std.mem.concat(p.a, parse.Attr, &.{ el.attrs, &.{attr} });
            },
            .function => try p.function(el, im),
            .bad => unreachable,
        }
        return null;
    }

    fn function(p: *P, el: *parse.Element, im: *const Import) E!void {
        const name = im.name;
        const file = im.file;
        const at = el.tag.start;
        var host: std.ArrayList(parse.Attr) = .empty;
        var binds: std.ArrayList(parse.Attr) = .empty;
        var handlers: std.ArrayList(parse.Attr) = .empty;
        var props: std.ArrayList(parse.Attr) = .empty;
        for (el.attrs) |x| {
            const n = p.text(x.name);
            // `onPick={|v| ...}` is no `.on` form, and a function is no prop.
            if (x.form == .on or (std.mem.startsWith(u8, n, "on") and x.value == .expr and std.mem.startsWith(u8, p.text(x.value.expr.span), "|"))) {
                try handlers.append(p.a, x);
                continue;
            }
            if (gen.kindOf(p.in.schema, x) == .bind) {
                if (x.value != .expr) return p.fail(x.name.start, "JS PROP", "`{s}` needs a path in braces: `{s}={{picked}}`.", .{ n, n });
                try binds.append(p.a, x);
            } else if (x.form == .directive or isHostAttr(n)) {
                try host.append(p.a, x);
                continue;
            }
            const field = p.text(x.arg);
            if (!isField(field)) return p.fail(x.name.start, "JS PROP", "`{s}`: `{s}` gets its props as one object, and `{s}` is no name of a field. Write small letters, digits and `_`, as `help_text`.", .{ n, file, field });
            for (props.items) |y| if (eql(u8, p.text(y.arg), field)) return p.fail(x.name.start, "JS PROP", "`{s}` is on this `<{s}>` two times. A `bind:{s}` gives the value to `{s}` too.", .{ field, name, field, file });
            try props.append(p.a, x);
        }
        for (handlers.items, 0..) |x, k| try host.append(p.a, try p.handler(x, name, binds.items, handlers.items[0..k]));
        try host.append(p.a, try p.static(at, "data-js", try mark(p.a, .js, try markPath(p.a, p.in.files.package, im.key))));
        const props_name = try p.wrote(at, "props");
        try p.out.appendSlice(p.a, "=");
        const start = (try p.wrote(at, "{")).start;
        for (props.items, 0..) |x, k| {
            if (k > 0) try p.out.appendSlice(p.a, ",");
            try p.out.append(p.a, ' ');
            try p.copy(x.arg);
            try p.out.appendSlice(p.a, ": ");
            switch (x.value) {
                .none => _ = try p.wrote(x.name.start, "Bool.True"),
                .text => |t| _ = try p.wrote(t.start, try gen.rocStr(p.a, try gen.decode(p.a, p.text(t)))),
                .expr => |e| {
                    try p.copy(e.span);
                    // It can end with a comment.
                    if (std.mem.indexOfScalar(u8, p.text(e.span), '#') != null) try p.out.append(p.a, '\n');
                },
                .mixed => return p.fail(x.name.start, "JS PROP", "A prop is `name=\"text\"` or `name={{expr}}`.", .{}),
            }
        }
        try p.out.appendSlice(p.a, " }");
        var why_at: u32 = 0;
        const end: u32 = @intCast(p.out.items.len);
        const toks = lex.lexAll(p.a, p.out.items, start, end, &why_at) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return p.fail(at, "JS PROP", "boink: the props of `<{s}>` do not lex. This is a boink bug: please report it.", .{name}),
        };
        try p.out.append(p.a, '\n');
        try host.append(p.a, .{ .name = props_name, .form = .plain, .prefix = "", .arg = props_name, .mods = &.{}, .value = .{ .expr = .{ .span = .{ .start = start, .end = end }, .toks = toks } } });
        if (binds.items.len > 0) {
            const on = try p.wrote(binds.items[0].name.start, "onjs");
            try p.out.append(p.a, '=');
            const param = try p.wrote(binds.items[0].name.start, "_");
            try p.out.append(p.a, '\n');
            try host.append(p.a, .{ .name = on, .form = .on, .prefix = "on", .arg = .{ .start = on.start + 2, .end = on.end }, .mods = &.{}, .value = binds.items[0].value, .param = param });
        }
        el.sends = .{ .file = file, .binds = binds.items };
        el.tag = try p.wrote(at, host_tag);
        try p.out.append(p.a, '\n');
        el.attrs = host.items;
    }

    /// `on<name>` of the use `<tag>`: the handler of the values that `send({ name: v })` gives. js.js
    /// sends each as the event `js-name` (`_` as `-`, which an event name can hold). `earlier`: the
    /// handlers before it.
    fn handler(p: *P, x: parse.Attr, tag: []const u8, binds: []const parse.Attr, earlier: []const parse.Attr) E!parse.Attr {
        const at = x.name.start;
        const written = p.text(x.name)[0 .. std.mem.indexOfScalar(u8, p.text(x.name), '|') orelse p.text(x.name).len];
        const sent = written["on".len..];
        if (!isSent(sent)) return p.fail(at, "JS EVENT", "`{s}`: a handler of `<{s}>` is `on` and a name that the file gives to `send`: small letters, digits and `_`, as `onitem_picked`.", .{ written, tag });
        for (x.mods) |m| if (!isHandlerWord(p.text(m))) return p.fail(at, "JS EVENT", "`{s}|{s}`: the handler of `<{s}>` gets the value that `send` gives, so it takes no path: write `{s}={{|v| ...}}` and read the part of `v`.", .{ written, p.text(m), tag, written });
        for (binds) |b| if (eql(u8, p.text(b.arg), sent)) return p.fail(at, "COMPONENT EVENT", "`{s}` and `bind:{s}` are both on this `<{s}>`, and `send({{ {s}: ... }})` can do one of them only. A bind is for state, and a handler is for something that happens: remove one.", .{ written, sent, tag, sent });
        for (earlier) |y| if (eql(u8, p.text(y.arg), sent)) return p.fail(at, "COMPONENT EVENT", "`{s}` is on this `<{s}>` two times.", .{ written, tag });

        const event = try std.fmt.allocPrint(p.a, "{s}{s}", .{ sent_event, sent });
        std.mem.replaceScalar(u8, event, '_', '-');
        const name = try p.wrote(at, try std.fmt.allocPrint(p.a, "on{s}", .{event}));
        try p.out.append(p.a, '\n');
        var out = x;
        out.name = name;
        out.arg = .{ .start = name.start + 2, .end = name.end };
        return out;
    }
};

/// The event of a function component's element for `send({ name: v })` is this and `name`.
pub const sent_event = "js-";

fn isSent(name: []const u8) bool {
    for (name) |c| if (!(std.ascii.isLower(c) or std.ascii.isDigit(c) or c == '_')) return false;
    return name.len > 0 and std.ascii.isLower(name[0]);
}

fn isHandlerWord(word: []const u8) bool {
    for (gen.handler_words) |w| if (eql(u8, w, word)) return true;
    return false;
}

/// The attributes of a function component that are on its element, not in its props.
fn isHostAttr(name: []const u8) bool {
    for ([_][]const u8{ "id", "class", "style" }) |x| if (eql(u8, name, x)) return true;
    return std.mem.startsWith(u8, name, "data-") or std.mem.startsWith(u8, name, "aria-");
}

fn isField(name: []const u8) bool {
    if (name.len == 0 or !std.ascii.isLower(name[0]) or lex.isKeyword(name)) return false;
    for (name) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_')) return false;
    return true;
}

/// The imports of `file` that a `.js` file answers.
fn importsOf(in: In) E![]Import {
    var out: std.ArrayList(Import) = .empty;
    const in_package = in.files.inPackage();
    for (in.file.scripts) |s| for (try importsm.scan(in.a, s.body.text(in.src))) |im| {
        const at = s.body.start + im.at;
        const end: u32 = @intCast(std.mem.indexOfScalarPos(u8, in.src[0..s.body.end], at, '\n') orelse s.body.end);
        const rest = std.mem.trim(u8, in.src[at + "import".len .. end], " \t\r");
        const key = switch (try importsm.targetOf(in.a, importsm.dirOf(in.files.from), im)) {
            .key => |k| k,
            else => continue,
        };
        const name = im.name;
        const ext, const text = for (extensions) |x| {
            if (in.files.read(key, x)) |t| break .{ x, t };
        } else {
            // A package has no plugins and no routes: each of its modules is a file. A missing file of an
            // import by path is IMPORT NOT FOUND (imports.zig).
            if (in_package and im.form == .plain and !in.files.has(key, ".boink") and !in.files.has(key, ".roc"))
                return in.diag.report(at, "JS MISSING", "The package has no file of `{s}`: no `{s}.boink`, `{s}.roc`, `{s}.js` or `{s}.ts` beside this template. Add the file to the package, or remove the import.", .{ name, name, name, name, name });
            continue;
        };
        const file = try std.fmt.allocPrint(in.a, "{s}{s}", .{ key, ext });
        if (in.files.has(key, ".boink")) return in.diag.report(at, "JS NAME", "`{s}` and `{s}.boink` are both here, and `<{s}>` can be one of them only. Rename one.", .{ file, key, name });
        if (eql(u8, ext, ".js") and in.files.has(key, ".ts")) return in.diag.report(at, "JS NAME", "`{s}.js` and `{s}.ts` are both here, and `<{s}>` can be one of them only. Rename one.", .{ key, key, name });
        // A Roc module: `<Chart>` is no component then.
        if (in.files.has(key, ".roc")) continue;
        // Only an import by path gives the tag another name.
        const same = eql(u8, name, importsm.lastPart(im.path));
        const only = if (same or !im.isPath()) im.path else try std.mem.concat(in.a, u8, &.{ im.path, " as ", name });
        if (!eql(u8, rest, only)) return in.diag.report(at, "JS IMPORT", "`{s}` is a component, and its import is only `import {s}`: the name is the tag.", .{ file, only });
        try out.append(in.a, .{ .name = name, .at = at, .end = end, .key = key, .file = file, .text = text });
    };
    return out.items;
}

/// `in.src` with the tail, where the uses of the components of `.js` files are elements (the table
/// above). Spaces are in place of their imports, which name no Roc module.
pub fn lower(in: In) E![]const u8 {
    var p: P = .{ .in = in, .a = in.a, .out = .empty, .imports = try importsOf(in), .binds = try importsm.bindingsOf(in.a, in.files.from, try importsm.scanTemplate(in.a, in.src)) };
    try p.out.appendSlice(in.a, in.src);
    if (in.diag.tail.items.len == 0) in.diag.tail_at = @intCast(in.src.len);
    in.file.nodes = try p.nodes(in.file.nodes);
    try p.stylesheet();
    for (p.imports) |x| {
        if (!x.used) try in.diag.warn(x.at, "JS UNUSED", "Nothing in this file uses `<{s}>`, so the page does not load `{s}`. Remove the import.", .{ x.name, x.file });
        @memset(p.out.items[x.at..x.end], ' ');
    }
    if (in.diag.tail.items.len == 0) in.diag.tail_at = std.math.maxInt(u32);
    return p.out.items;
}

test "kindOf: a function, the name of a web component, and what is no component" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Case = struct { text: []const u8, want: []const u8 };
    for ([_]Case{
        .{ .text = "export default (node) => {};", .want = "function" },
        .{ .text = "export default function draw() {}", .want = "function" },
        .{ .text = "const f = () => {};\nexport default f;", .want = "function" },
        .{ .text = "const f = () => {};\nexport { f as g, f as default };", .want = "function" },
        .{ .text = "export default 'a' + '-b';", .want = "function" },
        .{ .text = "export default 'sl-switch';", .want = "sl-switch" },
        .{ .text = "export default \"sl-switch\"\nlet x = 1", .want = "sl-switch" },
        .{ .text = "export default 'x-a' // the name", .want = "x-a" },
        // A regular expression with a quote and a template string with the line.
        .{ .text = "const r = /[`'\"]/;\nconst t = `\nexport default 'no-no';\n${[1].map((x) => `${x}`)}`;\n/*\nexport default 'no-no';\n*/\nexport default 'yes-1';\n", .want = "yes-1" },
        // boink cannot tell a division from a regular expression here: it reads the lines.
        .{ .text = "if (a) {} /b/g;\nlet y = f() /2/ 1; `", .want = "function" },
        .{ .text = "let `;\nexport default 'x-b';", .want = "x-b" },
        .{ .text = "", .want = "JS DEFAULT" },
        .{ .text = "module.exports = 1; function f() { return { export: 1 }; }", .want = "JS DEFAULT" },
        .{ .text = "export { a };", .want = "JS DEFAULT" },
        .{ .text = "export { default as a } from './b.js';", .want = "JS DEFAULT" },
        .{ .text = "export default 3;", .want = "JS DEFAULT" },
        .{ .text = "export default ['a-b'];", .want = "JS DEFAULT" },
        .{ .text = "export default 'switch';", .want = "JS DEFAULT" },
        .{ .text = "export { default } from '@acme/chart/boink.js';", .want = "function" },
    }) |c| {
        const got = switch (try kindOf(a, "Chart.js", c.text)) {
            .function => "function",
            .element => |tag| tag,
            .bad => |b| b.title,
        };
        std.testing.expectEqualStrings(c.want, got) catch |e| {
            std.debug.print("the file:\n{s}\n", .{c.text});
            return e;
        };
    }
}

test "needsBundle: an import of a file or a package, and TypeScript" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{
        "import 'a';\nexport default 'a-b';",
        "import a, { b as c } from 'a';\nexport default a;",
        "export * from 'a';\nexport default 'a-b';",
        "export { default } from './b.js';",
        "export default async () => { await import('./b.js'); };",
        "export default (n) => import(n);",
        // Text that the tokenizer cannot read.
        "let `;\nimport 'a';",
    }) |text| std.testing.expect(try needsBundle(a, "Chart.js", text)) catch |e| {
        std.debug.print("the file:\n{s}\n", .{text});
        return e;
    };
    for ([_][]const u8{
        "// import 'a';\nexport default 'a-b';",
        "const u = import.meta.url; const o = { import: 'a' }; o.import('b');\nexport default 'a-b';",
        "export const from = 'a';\nexport default 'a-b';",
        "const t = `import 'a'`;\nexport default () => {};",
        "let `;",
    }) |text| std.testing.expect(!try needsBundle(a, "Chart.js", text)) catch |e| {
        std.debug.print("the file:\n{s}\n", .{text});
        return e;
    };
    try std.testing.expect(try needsBundle(a, "Chart.ts", "export default () => {};"));
}

test "asBody: the default export of a file as the result of a function" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][2][]const u8{
        .{ "export default 'a-b';", "const boink_default = 'a-b';\nreturn { default: boink_default };\n" },
        .{ "f();\nexport default function f() {}", "f();\nfunction f() {}\nreturn { default: f };\n" },
        .{ "export default async function* g() {}", "async function* g() {}\nreturn { default: g };\n" },
        .{ "export default function (n) {}\n(1)", "function boink_default (n) {}\n(1)\nreturn { default: boink_default };\n" },
        .{ "export default class extends A {}", "class boink_default extends A {}\nreturn { default: boink_default };\n" },
        .{ "export const x = { export: 1 };\nexport default async (n) => n;", "const x = { export: 1 };\nconst boink_default = async (n) => n;\nreturn { default: boink_default };\n" },
    }) |c| {
        var why: []const u8 = "";
        try std.testing.expectEqualStrings(c[1], (try asBody(a, c[0], &why)).?);
    }
    var why: []const u8 = "";
    try std.testing.expect(try asBody(a, "const f = 1;\nexport { f as default };", &why) == null);
    try std.testing.expect(why.len > 0);
}

test "marked: the paths of the marks in texts, and no text that only looks like one" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var wasm: std.ArrayList(u8) = .empty;
    for ([_][]const u8{ "lib/ui/Chart", "Chart", "lib/ui/Chart", "lib/other_2/Chart", "charts/Chart", "_pkg/charts/Chart", "_pkg/charts/_pkg/ui_2/lib/Chart" }) |path| try wasm.appendSlice(a, try mark(a, .js, path));
    for ([_][]const u8{ "", "../Up", "/etc/Abs", "lib/../Up", "lib//Two", "my-lib/Chart", "lib/chart", "a b/Chart", "x\x00/Chart", "_pkg/Chart", "_pkg/charts/../Up", "lib/_pkg/charts/Chart" }) |path| try wasm.appendSlice(a, try mark(a, .js, path));
    try wasm.appendSlice(a, try mark(a, .css, "Card"));
    try wasm.appendSlice(a, "boink:js/Last");
    const got = try std.mem.join(a, " ", try marked(a, .js, &.{ "boink:js/Page.js", wasm.items }));
    try std.testing.expectEqualStrings("Chart Page _pkg/charts/Chart _pkg/charts/_pkg/ui_2/lib/Chart charts/Chart lib/other_2/Chart lib/ui/Chart", got);
    try std.testing.expectEqualStrings("Card", (try marked(a, .css, &.{wasm.items}))[0]);
}

test "componentName: a file with a capital letter and one extension" {
    for ([_][]const u8{ "Chart2.js", "Chart2.ts" }) |f| try std.testing.expectEqualStrings("Chart2", componentName(f).?);
    for ([_][]const u8{ "chart.js", "Chart.tsx", ".js", "Chart.min.js", "../Chart.js", "Chart" }) |f| try std.testing.expect(componentName(f) == null);
}

test "jsfile paths: the copy, the mark and the names of a file of the app and of packages" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Case = struct { package: []const u8 = "", key: []const u8, copy: []const u8 = "", file: []const u8, mark: []const u8, name: []const u8, depth: usize = 0 };
    for ([_]Case{
        .{ .key = "Chart", .file = "Chart.js", .mark = "boink:js/Chart.js", .name = "Chart" },
        // A directory of the app with the name of a package.
        .{ .key = "charts/Chart", .file = "charts/Chart.js", .mark = "boink:js/charts/Chart.js", .name = "charts-Chart" },
        .{ .package = "charts", .key = "Chart", .copy = ".boink/app/_pkg/charts", .file = ".boink/app/_pkg/charts/Chart.js", .mark = "boink:js/_pkg/charts/Chart.js", .name = "_pkg-charts-Chart", .depth = 1 },
        .{ .package = "charts/ui_2", .key = "lib/Chart", .copy = ".boink/app/_pkg/charts/_pkg/ui_2", .file = ".boink/app/_pkg/charts/_pkg/ui_2/lib/Chart.js", .mark = "boink:js/_pkg/charts/_pkg/ui_2/lib/Chart.js", .name = "_pkg-charts-_pkg-ui_2-lib-Chart", .depth = 2 },
    }) |c| {
        const path = try markPath(a, c.package, c.key);
        try std.testing.expectEqualStrings(c.copy, try copyDir(a, "app", c.package));
        try std.testing.expectEqualStrings(c.file, try fileOf(a, "app", path, ".js"));
        try std.testing.expectEqualStrings(c.mark, try mark(a, .js, path));
        try std.testing.expectEqualStrings(c.name, try flatName(a, c.file, '-'));
        try std.testing.expectEqual(c.depth, depthOf(path));
        try std.testing.expectEqualStrings(c.package, try packageOf(a, c.file) orelse "");
    }
}

/// `lower` of the template `src` beside the files `files` (name, text) in a temporary directory.
fn lowerIn(a: Allocator, files: []const [2][]const u8, src: []const u8, package: []const u8, used: *std.ArrayList([]const u8)) !struct { out: ?[]const u8, said: []const u8 } {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    for (files) |f| try tmp.dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    var d: diagm.Diag = .{ .gpa = a, .file = "Page.boink", .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d, .schema = &schemam.html };
    var file = try ps.parseFile();
    const files_in: Files = .{ .a = a, .io = io, .dir = dir, .package = package, .copy_dir = try copyDir(a, "app", package), .used = used };
    const out = lower(.{ .a = a, .diag = &d, .src = src, .file = &file, .files = files_in, .schema = &schemam.html }) catch |e| switch (e) {
        error.Reported => return .{ .out = null, .said = d.out.items },
        else => return e,
    };
    return .{ .out = out, .said = d.out.items };
}

test "jsfile lower: a component of a package gets the package in the mark, and the copy path is used" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const good = "export default (node, props, send) => ({});";
    const src = "<script lang=\"roc\">\nimport Chart\n</script>\n\n<Chart n={1} />\n";
    var used: std.ArrayList([]const u8) = .empty;
    const r = try lowerIn(a, &.{.{ "Chart.js", good }}, src, "charts", &used);
    try std.testing.expect(r.out != null);
    try std.testing.expect(std.mem.indexOf(u8, r.out.?, "data-js=boink:js/_pkg/charts/Chart.js") != null);
    try std.testing.expectEqual(@as(usize, 1), used.items.len);
    try std.testing.expectEqualStrings(".boink/app/_pkg/charts/Chart.js", used.items[0]);
    // The same file of the app: its own name.
    used.clearRetainingCapacity();
    const app = try lowerIn(a, &.{.{ "Chart.js", good }}, src, "", &used);
    try std.testing.expect(std.mem.indexOf(u8, app.out.?, "data-js=boink:js/Chart.js") != null);
    try std.testing.expectEqualStrings("Chart.js", used.items[0]);
}

test "jsfile lower: JS MISSING at the import line of a package, and not for the app" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nimport core.Ctx\nimport Spark\n</script>\n\n<p></p>\n";
    var used: std.ArrayList([]const u8) = .empty;
    const r = try lowerIn(a, &.{}, src, "charts", &used);
    try std.testing.expect(r.out == null);
    try std.testing.expect(std.mem.indexOf(u8, r.said, "JS MISSING") != null);
    try std.testing.expect(std.mem.indexOf(u8, r.said, "Page.boink:3:1") != null);
    try std.testing.expect(std.mem.indexOf(u8, r.said, "no `Spark.boink`, `Spark.roc`, `Spark.js` or `Spark.ts`") != null);
    // A package found by its main.roc, with no key from a build (`boink check` in the package).
    const by_main = try lowerIn(a, &.{.{ "main.roc", "package [Page] {}" }}, src, "", &used);
    try std.testing.expect(std.mem.indexOf(u8, by_main.said, "JS MISSING") != null);
    // A module of the package is a file: no message.
    for ([_][]const u8{ "Spark.boink", "Spark.roc" }) |name| {
        const ok = try lowerIn(a, &.{.{ name, "x" }}, src, "charts", &used);
        try std.testing.expect(ok.out != null);
    }
    // The app can have modules that no file has (routes, plugins): roc tells.
    const app = try lowerIn(a, &.{}, src, "", &used);
    try std.testing.expect(app.out != null);
}

test "css mark: each outermost element of a component with a stylesheet, on the web only" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "Card.css", .data = "p{}" });
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});

    const Case = struct { module: []const u8 = "Card", schema: *const schemam.Schema = &schemam.html, body: []const u8, marks: usize, warns: bool = false };
    for ([_]Case{
        // Only the outer element, not what is inside it.
        .{ .body = "<div><p><b>x</b></p></div>", .marks = 1 },
        .{ .body = "{#if a}<p>x</p>{:else if b}<b>y</b>{:else}<i>z</i>{/if}", .marks = 3 },
        .{ .body = "{#each xs as x}<p>x</p>{:else}<b>none</b>{/each}", .marks = 2 },
        .{ .body = "{#match m}{:case A}<p>x</p>{:case B}<b>y</b>{/match}", .marks = 2 },
        // The content of another component is this file's own markup.
        .{ .body = "<Panel><p>x</p><b>y</b></Panel>", .marks = 2 },
        .{ .body = "<Panel />", .marks = 0, .warns = true },
        .{ .body = "<boink:head><meta name=\"x\" content=\"y\" /></boink:head><main>x</main>", .marks = 1 },
        // No `Other.css`.
        .{ .module = "Other", .body = "<p>x</p>", .marks = 0 },
        .{ .schema = &schemam.dvui, .body = "<label>x</label>", .marks = 0 },
        .{ .schema = &schemam.blitz, .body = "<p>x</p>", .marks = 0 },
    }) |c| {
        var diag: diagm.Diag = .{ .gpa = a, .file = "Card.boink", .src = c.body };
        var ps: parse.Parser = .{ .src = c.body, .gpa = a, .diag = &diag, .schema = c.schema };
        var file = try ps.parseFile();
        var sheets: std.ArrayList(Sheet) = .empty;
        const out = try lower(.{ .a = a, .diag = &diag, .src = c.body, .file = &file, .schema = c.schema, .module = c.module, .files = .{ .a = a, .io = io, .dir = dir, .sheets = &sheets } });
        errdefer std.debug.print("the case: {s} {s}\n", .{ c.module, c.body });
        try std.testing.expectEqual(c.marks, std.mem.count(u8, out, "data-css=boink:css/Card.css"));
        try std.testing.expectEqual(c.warns, std.mem.indexOf(u8, diag.out.items, "CSS UNUSED") != null);
        try std.testing.expectEqual(@intFromBool(c.marks > 0), sheets.items.len);
    }
}

test "css mark: a stylesheet of a package copy has the package in its mark and two paths" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "Card.css", .data = "p{}" });
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    var diag: diagm.Diag = .{ .gpa = a, .file = "Card.boink", .src = "<p>x</p>" };
    var ps: parse.Parser = .{ .src = "<p>x</p>", .gpa = a, .diag = &diag, .schema = &schemam.html };
    var file = try ps.parseFile();
    var sheets: std.ArrayList(Sheet) = .empty;
    const out = try lower(.{ .a = a, .diag = &diag, .src = "<p>x</p>", .file = &file, .schema = &schemam.html, .module = "Card", .files = .{ .a = a, .io = io, .dir = dir, .package = "charts/ui", .copy_dir = ".boink/app/_pkg/charts/_pkg/ui", .sheets = &sheets } });
    try std.testing.expect(std.mem.indexOf(u8, out, "data-css=boink:css/_pkg/charts/_pkg/ui/Card.css") != null);
    try std.testing.expectEqual(1, sheets.items.len);
    try std.testing.expectEqualStrings(".boink/app/_pkg/charts/_pkg/ui/Card.css", sheets.items[0].copy);
    try std.testing.expectEqualStrings(try std.fs.path.resolve(a, &.{ dir, "Card.css" }), sheets.items[0].source);
}
