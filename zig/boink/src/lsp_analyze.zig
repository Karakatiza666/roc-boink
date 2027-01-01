//! What `boink lsp` says about one template (docs/TEMPLATES_DESIGN.md 12.2): its
//! diagnostics as it is typed, completions and definitions. Everything here is
//! a pure function of the template's text (and the modules that it imports or
//! that are beside it, read from the open buffers or the disk), so the server can run it in-process or in a
//! child process (`boink lsp --worker`, lsp.zig) that guards against a crash
//! or a hang of the parser.
//!
//! The diagnostics are boink's own: `gen.compile` runs P1 to P8 on the buffer
//! and `Diag.items` holds its messages as data (section 7), so a template gets
//! exactly the messages `boink emit` prints. Completion and definition read
//! boink's parse tree (`parse.Parser`), its script scan (`parse.scanScript`,
//! `parse.recordFields`) and the scope rules of 4.4 on that tree (scope.zig, shared
//! with boink). Hover gives the
//! type P3 knows for a name and, from `gen.compile` with `.explain = .json` (W3),
//! the read or write set of the hole, handler, keys or label scope at the point.

const std = @import("std");
const sortm = @import("sort.zig");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const parse = @import("parse.zig");
const gen = @import("gen.zig");
const loadsm = @import("loads.zig");
const jsfilem = @import("jsfile.zig");
const pkgfilem = @import("pkgfile.zig");
const lex = @import("lex.zig");
const near = @import("near.zig");
const knownm = @import("known.zig");
const schemam = @import("schema.zig");
const diagm = @import("diag.zig");
const scopem = @import("scope.zig");
const contentm = @import("content.zig");
const ariam = @import("aria.zig");
const tw = @import("typewalk.zig");
const routesm = @import("routes.zig");
const importsm = @import("imports.zig");
const app_pathm = @import("app_path.zig");
const runnerm = @import("runner.zig");

pub const Position = struct { line: u32, character: u32 };
pub const Range = struct { start: Position, end: Position };

/// A buffer the editor has open: its text wins over the file's.
pub const Doc = struct { path: []const u8, text: []const u8 };

/// One question about one template. `good` is the last text of the document
/// whose markup parsed, for completion while the buffer is broken.
pub const Request = struct {
    op: []const u8, // "diagnose", "complete", "define", "hover"
    path: []const u8,
    text: []const u8,
    good: ?[]const u8 = null,
    position: Position = .{ .line = 0, .character = 0 },
    open: []const Doc = &.{},
    /// The frontend schema: the elements, attributes, directives and events to complete.
    schema: *const schemam.Schema = &schemam.html,
};

// ---- positions ----

/// A byte offset as the protocol counts: lines, and UTF-16 code units in the
/// line (a 4-byte UTF-8 sequence is two). From roux's `position_of`.
pub fn positionOf(src: []const u8, offset: usize) Position {
    const off = @min(offset, src.len);
    const before = src[0..off];
    const line_start = if (std.mem.lastIndexOfScalar(u8, before, '\n')) |n| n + 1 else 0;
    var character: u32 = 0;
    var at = line_start;
    while (at < off) {
        const n = std.unicode.utf8ByteSequenceLength(src[at]) catch 1;
        character += if (n == 4) 2 else 1;
        at += n;
    }
    return .{ .line = @intCast(std.mem.count(u8, before, "\n")), .character = character };
}

/// The byte offset of a position: past its line's end is the line's end, past
/// the last line the end of the text.
pub fn offsetOf(src: []const u8, pos: Position) u32 {
    var line_start: usize = 0;
    for (0..pos.line) |_| {
        const nl = std.mem.indexOfScalarPos(u8, src, line_start, '\n') orelse return @intCast(src.len);
        line_start = nl + 1;
    }
    var at = line_start;
    var character: u32 = 0;
    while (at < src.len and src[at] != '\n' and character < pos.character) {
        const n = std.unicode.utf8ByteSequenceLength(src[at]) catch 1;
        character += if (n == 4) 2 else 1;
        at = @min(at + n, src.len);
    }
    return @intCast(at);
}

fn rangeOf(src: []const u8, start: usize, end: usize) Range {
    return .{ .start = positionOf(src, start), .end = positionOf(src, @max(start, end)) };
}

// ---- diagnostics as you type (P1 to P8, no roc) ----

pub const Diagnostic = struct {
    range: Range,
    severity: u8, // 1 error, 2 warning
    code: []const u8,
    source: []const u8 = "boink",
    message: []const u8,
};

pub const Diagnosed = struct {
    /// The markup parsed (P1, P2): the text can serve completion later.
    parsed: bool,
    diagnostics: []const Diagnostic,
    /// The modules that the template imports or names by a tag, each as its path with no
    /// extension: the server checks it again after an edit of one of them.
    uses: []const []const u8 = &.{},
};

/// The messages `boink emit` gives for this text, as diagnostics.
pub fn diagnose(a: Allocator, path: []const u8, src: []const u8) Allocator.Error!Diagnosed {
    return (try diagnoseText(a, &schemam.html, path, src, null, null, null, null, null)).r;
}

/// A route file (RT3): the tree of its app (read from the disk, the open buffers winning)
/// and its entry, which give it its role, names and module.
/// `file` is null for a file in the tree that is not a route file (ROUTE FILE).
const RouteHit = struct { tree: routesm.Tree, file: ?routesm.File, rel: []const u8, app_dir: []const u8 };

fn routeHit(a: Allocator, io: Io, req: Request) Allocator.Error!?RouteHit {
    const at = routesm.appOf(req.path) orelse return null;
    const disk = (routesm.readDisk(a, io, at.app_dir) catch return null) orelse return null;
    const entries = try a.dupe(routesm.Entry, disk);
    for (entries) |*e| {
        const p = try std.fs.path.join(a, &.{ at.app_dir, e.rel });
        if (std.mem.eql(u8, p, req.path)) e.text = req.text else for (req.open) |d| if (std.mem.eql(u8, d.path, p)) {
            e.text = d.text;
        };
    }
    const modules = routesm.appModules(a, io, at.app_dir) catch &.{};
    const tree = try routesm.scan(a, entries, .{ .modules = modules, .schema = req.schema });
    return .{ .tree = tree, .file = if (tree.byRel(at.rel)) |f| f.* else null, .rel = at.rel, .app_dir = at.app_dir };
}

const Compiled = struct { r: Diagnosed, file: ?parse.File, compiled: bool };

/// `comps`: the sources of the components it uses, for the checks of their slots (JF7). `js`: the files beside it.
fn diagnoseText(a: Allocator, sc: *const schemam.Schema, path: []const u8, src: []const u8, comps: ?scopem.Components, hit: ?RouteHit, uses: ?near.AppUses, js: ?jsfilem.Files, npm: ?pkgfilem.Files) Allocator.Error!Compiled {
    const base = std.fs.path.basename(path);
    const rf: ?routesm.File = if (hit) |h| h.file else null;
    const module = if (rf) |f| f.module else if (std.mem.endsWith(u8, base, ".boink")) base[0 .. base.len - ".boink".len] else base;
    var out: std.ArrayList(Diagnostic) = .empty;
    if (fileNameProblem(module)) |why| {
        try out.append(a, .{ .range = rangeOf(src, 0, 0), .severity = 1, .code = "FILE NAME", .message = why });
    }
    var d0: diagm.Diag = .{ .gpa = a, .file = base, .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d0, .schema = sc };
    const file: ?parse.File = ps.parseFile() catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Reported => null,
    };
    var d: diagm.Diag = .{ .gpa = a, .file = base, .src = src };
    // The route scan's own messages at this file (RT3): ROUTE CLASH, ROUTE NAME, ...
    if (hit) |h| for (h.tree.messages) |m| if (std.mem.eql(u8, m.rel, h.rel)) try out.append(a, .{
        .range = rangeOf(src, m.pos, wordEnd(src, m.pos)),
        .severity = if (m.kind == .err) 1 else 2,
        .code = m.title,
        .message = m.body,
    });
    const route: ?gen.Route = if (rf) |f| f.route else null;
    // A file of a tree with errors has no names: as `boink emit`, only the scan's messages.
    if (hit != null and rf == null) return .{ .r = .{ .parsed = file != null, .diagnostics = out.items }, .file = file, .compiled = false };
    const compiled = if (gen.compile(a, src, .{ .file = base, .module = module, .schema = sc, .comps = comps, .js = js, .npm = npm, .route = route, .app_uses = uses }, &d)) |_| true else |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Reported => false,
    };
    for (d.items.items) |m| try out.append(a, fromMessage(src, m));
    return .{ .r = .{ .parsed = file != null, .diagnostics = out.items }, .file = file, .compiled = compiled };
}

/// `diagnose`, and as `boink emit` after a compile: each use of a sibling component
/// checked against the component's `Props` and `Binds` (scope.zig `checkUses`), and the focus calls'
/// literal ids (scope.zig `checkFocus`), the component read from its open buffer, else
/// its file. These change with the component, so the server
/// diagnoses a template again after an edit of a component it uses (`uses`).
pub fn diagnoseUses(a: Allocator, io: Io, req: Request) Allocator.Error!Diagnosed {
    var an = try Analyzer.init(a, io, req);
    const open = try a.alloc(near.Open, req.open.len);
    for (req.open, open) |d, *o| o.* = .{ .path = d.path, .text = d.text };
    var app_files: near.Files = .{ .a = a, .io = io, .dir = an.root, .self = req.text, .open = open };
    // The public names of a package are for its consumers.
    const dir = std.fs.path.dirname(req.path) orelse ".";
    const own = near.belongs(a, io, if (an.route) |h| h.app_dir else dir, if (an.route) |h| h.app_dir else null) catch false;
    var npm: pkgfilem.Store = .{ .a = a, .io = io, .app_dir = an.root, .mode = .look };
    const all: scopem.Components = .{ .ctx = &an, .textOf = Analyzer.componentFor, .route = Analyzer.routeFor };
    const siblings = try all.at(a, an.key, req.text);
    const c = try diagnoseText(a, req.schema, req.path, req.text, siblings, an.route, if (own) app_files.uses() else null, .{ .a = a, .io = io, .dir = an.root, .from = an.key }, .{ .store = &npm, .dir = if (an.route) |h| std.fs.path.dirname(h.rel) orelse "" else importsm.dirOf(an.key), .prefix = "" });
    var r = c.r;
    var out: std.ArrayList(Diagnostic) = .empty;
    try out.appendSlice(a, r.diagnostics);
    r.uses = try checkImports(&an, open, &out);
    r.diagnostics = out.items;
    const file = c.file orelse return r;
    // boink checks the uses only once the template compiled (main.zig `compileFile`).
    if (!c.compiled) return r;
    for (try scopem.checkUses(a, req.schema, req.text, file.nodes, try scopem.componentsOf(a, req.text, file.nodes, siblings))) |x| try out.append(a, .{
        .range = rangeOf(req.text, x.start, x.end),
        .severity = switch (x.severity) {
            .err => 1,
            .warning => 2,
        },
        .code = x.title,
        .message = x.message,
    });
    // KT4: a focus call's literal id that no element has (scope.zig `checkFocus`).
    for (try scopem.checkFocus(a, req.schema, req.text, file, siblings)) |x| try out.append(a, .{
        .range = rangeOf(req.text, x.start, x.end),
        .severity = 1,
        .code = x.title,
        .message = x.message,
    });
    // MW1: nestings that the browser's HTML parser changes (content.zig), warnings.
    for (try contentm.check(a, req.schema, req.text, file, siblings)) |x| try out.append(a, .{
        .range = rangeOf(req.text, x.start, x.end),
        .severity = 2,
        .code = x.title,
        .message = x.message,
    });
    // KT5: roles, states and properties, id references (aria.zig), warnings.
    for (try ariam.check(a, req.schema, req.text, file, siblings)) |x| try out.append(a, .{
        .range = rangeOf(req.text, x.start, x.end),
        .severity = 2,
        .code = x.title,
        .message = x.message,
    });
    r.diagnostics = out.items;
    return r;
}

/// What boink checks before it runs roc (imports.zig): the imports of the template and the files
/// that its tags name, then a cycle of imports through it. The result is `Diagnosed.uses`.
fn checkImports(an: *Analyzer, open: []const near.Open, out: *std.ArrayList(Diagnostic)) Allocator.Error![]const []const u8 {
    const a = an.a;
    var tree: importsm.Tree = .{ .a = a, .io = an.io, .root = an.root, .entry_file = an.entry, .open = open, .schema = an.req.schema };
    tree.plugins = an.read(try an.pathOf(runnerm.build_file)) != null;
    // A buffer that is not on the disk yet is a module too.
    const prefix = if (std.mem.eql(u8, an.root, ".")) "" else try std.mem.concat(a, u8, &.{ an.root, "/" });
    for (open) |o| {
        if (!std.mem.startsWith(u8, o.path, prefix)) continue;
        Io.Dir.cwd().access(an.io, o.path, .{}) catch try tree.made.put(a, withoutExt(o.path[prefix.len..]), {});
    }
    if (an.route) |h| for (h.tree.files) |f| try tree.made.put(a, f.module, {});
    const self: importsm.File = .{ .key = an.key, .kind = .boink, .path = an.req.path, .src = an.req.text, .route = if (an.route) |h| h.rel else null };
    const checked = try tree.check(self);
    for (checked.problems) |p| try out.append(a, fromProblem(an.req.text, p));
    // A cycle of tags alone has the message of the compile.
    const clean = for (out.items) |d| {
        if (d.severity == 1) break false;
    } else true;
    if (clean and checked.uses.len > 0) {
        const followed = try tree.follow(&.{self});
        if (try tree.firstCycle(&followed)) |p| try out.append(a, fromProblem(an.req.text, p));
    }
    const uses = try a.alloc([]const u8, checked.uses.len);
    for (checked.uses, uses) |u, *path| path.* = try an.pathOf(u.key);
    return uses;
}

fn fromProblem(src: []const u8, p: importsm.Problem) Diagnostic {
    return .{ .range = rangeOf(src, p.at, wordEnd(src, p.at)), .severity = 1, .code = p.title, .message = p.message };
}

fn withoutExt(path: []const u8) []const u8 {
    return path[0 .. path.len - std.fs.path.extension(path).len];
}

/// The one place that turns a message of boink into a diagnostic.
fn fromMessage(src: []const u8, m: diagm.Message) Diagnostic {
    return .{
        .range = rangeOf(src, m.pos, wordEnd(src, m.pos)),
        .severity = if (m.kind == .err) 1 else 2,
        .code = m.title,
        .message = m.body,
    };
}

/// boink's rule for the file name (main.zig `compileFile`): it is the module name.
fn fileNameProblem(module: []const u8) ?[]const u8 {
    if (module.len == 0 or !std.ascii.isUpper(module[0])) return "The file name is the module name and must start with a capital letter.";
    for (module) |c| if (!std.ascii.isAlphanumeric(c)) return "The file name is the module name: letters and digits only.";
    return null;
}

/// The end of what a message at `pos` points at: a name, a tag (`<li`), a block
/// tag (`{/each`), else one character.
fn wordEnd(src: []const u8, pos: usize) usize {
    var e = @min(pos, src.len);
    if (e >= src.len) return e;
    if (src[e] == '<' or src[e] == '{') {
        e += 1;
        if (e < src.len and (src[e] == '/' or src[e] == '#' or src[e] == ':' or src[e] == '@')) e += 1;
        while (e < src.len and (isWord(src[e]) or src[e] == ':')) e += 1;
        return e;
    }
    if (!isWord(src[e])) return e + 1;
    while (e < src.len and isWord(src[e])) e += 1;
    return e;
}

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '!';
}

// ---- the lexical context of a point ----

const Owner = enum { hole, attr, block };

const Context = union(enum) {
    none,
    script,
    tag_name: struct { start: u32, closing: bool },
    attr_name: struct { tag: []const u8, start: u32 },
    /// In the quoted text value of attribute `name` of `tag`.
    attr_value: struct { tag: []const u8, name: []const u8 },
    block_word: struct { sigil: u8, start: u32 },
    /// In an expression: `start` is its first byte (after `{`); `word` the
    /// attribute name or the block word; `tag` the element of an attribute.
    /// `ty`: the static `type` of the element (`checkbox`), which picks a typed event of it.
    expr: struct { start: u32, owner: Owner, word: []const u8, tag: []const u8 = "", ty: []const u8 = "" },
};

const Scan = union(enum) { inside: Context, end: usize };

/// Where `off` is, read from the text alone, so that it works on a buffer that
/// does not parse (an unclosed hole while it is typed).
fn contextAt(sc: *const schemam.Schema, src: []const u8, off: usize) Context {
    var i: usize = 0;
    while (i < off and i < src.len) {
        if (std.mem.startsWith(u8, src[i..], "<!--")) {
            const e = std.mem.indexOfPos(u8, src, i + 4, "-->") orelse return .none;
            if (off < e + 3) return .none;
            i = e + 3;
        } else if (std.mem.startsWith(u8, src[i..], "<script")) {
            const gt = std.mem.indexOfScalarPos(u8, src, i, '>') orelse return .none;
            if (off <= gt) return .none;
            const e = std.mem.indexOfPos(u8, src, gt, "</script>") orelse return .script;
            if (off < e) return .script;
            if (off < e + 9) return .none;
            i = e + 9;
        } else if (src[i] == '<' and i + 1 < src.len and (src[i + 1] == '/' or std.ascii.isAlphabetic(src[i + 1]))) {
            switch (scanTag(sc, src, i, off)) {
                .inside => |c| return c,
                .end => |e| i = e,
            }
        } else if (src[i] == '{') {
            const sig: u8 = if (i + 1 < src.len) src[i + 1] else 0;
            if (sig == '#' or sig == ':' or sig == '/' or sig == '@') {
                const ws = i + 2;
                var we = ws;
                while (we < src.len and std.ascii.isAlphabetic(src[we])) we += 1;
                if (off <= we) return .{ .block_word = .{ .sigil = sig, .start = @intCast(ws) } };
                const close = balanced(src, we, '}');
                if (close == null or off <= close.?) return .{ .expr = .{ .start = @intCast(we), .owner = .block, .word = src[ws..we] } };
                i = close.? + 1;
            } else {
                const close = balanced(src, i + 1, '}');
                if (close == null or off <= close.?) return .{ .expr = .{ .start = @intCast(i + 1), .owner = .hole, .word = "" } };
                i = close.? + 1;
            }
        } else i += 1;
    }
    return .none;
}

/// The static `type="..."` of the start tag whose attributes begin at `from` (its tag name
/// ends there): what a typed event of an element with a `type` is picked by (FM10).
fn staticType(src: []const u8, from: usize) []const u8 {
    var i = from;
    while (i < src.len) {
        while (i < src.len and std.ascii.isWhitespace(src[i])) i += 1;
        if (i >= src.len or src[i] == '>' or src[i] == '<' or std.mem.startsWith(u8, src[i..], "/>")) return "";
        const as = i;
        while (i < src.len and !std.ascii.isWhitespace(src[i]) and src[i] != '=' and src[i] != '>' and src[i] != '<' and !std.mem.startsWith(u8, src[i..], "/>")) i += 1;
        const name = src[as..i];
        if (i >= src.len or src[i] != '=') continue;
        i += 1;
        if (i >= src.len) return "";
        const c = src[i];
        if (c == '{') {
            i = (balanced(src, i + 1, '}') orelse return "") + 1;
        } else if (c == '"' or c == '\'') {
            const e = std.mem.indexOfScalarPos(u8, src, i + 1, c) orelse return "";
            if (std.mem.eql(u8, name, "type") and std.mem.indexOfScalar(u8, src[i + 1 .. e], '{') == null) return src[i + 1 .. e];
            i = e + 1;
        } else {
            while (i < src.len and !std.ascii.isWhitespace(src[i]) and src[i] != '>') i += 1;
        }
    }
    return "";
}

fn scanTag(sc: *const schemam.Schema, src: []const u8, open: usize, off: usize) Scan {
    const closing = src[open + 1] == '/';
    const ns = open + 1 + @intFromBool(closing);
    var q = ns;
    while (q < src.len and (schemam.isTagChar(src[q]) or src[q] == '.')) q += 1;
    if (off <= q) return .{ .inside = .{ .tag_name = .{ .start = @intCast(ns), .closing = closing } } };
    const tag = src[ns..q];
    var i = q;
    while (true) {
        while (i < src.len and std.ascii.isWhitespace(src[i])) i += 1;
        if (i >= off) return .{ .inside = .{ .attr_name = .{ .tag = tag, .start = @intCast(off) } } };
        if (i >= src.len) return .{ .end = i };
        if (src[i] == '>') {
            if (closing or !sc.isRawContent(tag)) return .{ .end = i + 1 };
            // Raw content (`<style>`): no holes or tags up to `</tag`, so nothing to complete.
            var q2 = i + 1;
            const e = while (std.mem.indexOfPos(u8, src, q2, "</")) |e| {
                if (std.mem.startsWith(u8, src[e + 2 ..], tag)) break e;
                q2 = e + 2;
            } else src.len;
            if (off <= e) return .{ .inside = .none };
            return .{ .end = e };
        }
        if (std.mem.startsWith(u8, src[i..], "/>")) return .{ .end = i + 2 };
        if (src[i] == '<') return .{ .end = i }; // a new tag: this one was never closed
        const as = i;
        while (i < src.len and !std.ascii.isWhitespace(src[i]) and src[i] != '=' and src[i] != '>' and src[i] != '<' and !std.mem.startsWith(u8, src[i..], "/>")) i += 1;
        if (off <= i) return .{ .inside = .{ .attr_name = .{ .tag = tag, .start = @intCast(as) } } };
        const name = src[as..i];
        if (i >= src.len or src[i] != '=') continue;
        i += 1;
        if (i >= src.len) return .{ .end = i };
        const c = src[i];
        if (c == '{') {
            const close = balanced(src, i + 1, '}');
            if (close == null or off <= close.?) return .{ .inside = .{ .expr = .{ .start = @intCast(i + 1), .owner = .attr, .word = name, .tag = tag, .ty = staticType(src, q) } } };
            i = close.? + 1;
        } else if (c == '"' or c == '\'') {
            i += 1;
            while (i < src.len and src[i] != c) {
                if (src[i] == '{') {
                    const close = balanced(src, i + 1, '}');
                    if (close == null or off <= close.?) return .{ .inside = .{ .expr = .{ .start = @intCast(i + 1), .owner = .attr, .word = name, .tag = tag, .ty = staticType(src, q) } } };
                    i = close.? + 1;
                } else i += 1;
            }
            if (off <= i) return .{ .inside = .{ .attr_value = .{ .tag = tag, .name = name } } };
            i += 1;
        } else {
            while (i < src.len and !std.ascii.isWhitespace(src[i]) and src[i] != '>') i += 1;
            if (off <= i) return .{ .inside = .none };
        }
    }
}

/// The offset of the `closer` that ends the Roc text from `i`, brackets and
/// strings balanced; null at the end of the text.
fn balanced(src: []const u8, start: usize, closer: u8) ?usize {
    var i = start;
    while (i < src.len) {
        const c = src[i];
        switch (c) {
            '(' => i = (balanced(src, i + 1, ')') orelse return null) + 1,
            '[' => i = (balanced(src, i + 1, ']') orelse return null) + 1,
            '{' => i = (balanced(src, i + 1, '}') orelse return null) + 1,
            '"' => i = stringEnd(src, i) orelse return null,
            '\'' => {
                var q = i + 1;
                while (q < src.len and src[q] != '\'' and src[q] != '\n') : (q += 1) {
                    if (src[q] == '\\') q += 1;
                }
                i = q + 1;
            },
            ')', ']', '}' => {
                if (c == closer) return i;
                i += 1; // unbalanced: boink reports it
            },
            else => i += 1,
        }
    }
    return null;
}

/// The offset after the string literal at `i`, `${...}` balanced.
fn stringEnd(src: []const u8, i: usize) ?usize {
    var q = i + 1;
    while (q < src.len) {
        switch (src[q]) {
            '\\' => q += 2,
            '"' => return q + 1,
            '$' => if (q + 1 < src.len and src[q + 1] == '{') {
                q = (balanced(src, q + 2, '}') orelse return null) + 1;
            } else {
                q += 1;
            },
            else => q += 1,
        }
    }
    return null;
}

// ---- the template's model, scripts and siblings ----

const FieldRef = tw.FieldRef;

/// A template or Roc module: its text, its private script's type aliases and
/// names.
const Module = struct {
    path: []const u8,
    src: []const u8,
    aliases: []const parse.Alias = &.{},
    names: []const parse.Span = &.{},
    scripts: []const parse.Script = &.{},
    model: []const u8 = "Model",
    component: bool = false,
    fields: []const parse.Field = &.{},
    props: []const parse.Field = &.{},
    /// The names a static directive's arg can be (gen.zig `argNames`, E5).
    arg_names: gen.ArgNames = .{},
    boink: bool,
    /// The loads of its private script (LD5).
    loads: []const loadsm.Other = &.{},
    /// Its types for the type walk (typewalk.zig, shared with `boink check`).
    types: tw.Mod = .{ .path = "", .src = "", .dir = "." },
};

const TypeRef = tw.TypeRef;

const Analyzer = struct {
    a: Allocator,
    io: Io,
    req: Request,
    /// The place of the template (imports.zig): the directory that `/` of an import means, its key
    /// there, and the names that its imports give.
    root: []const u8,
    /// The app file of the root.
    entry: []const u8,
    key: []const u8,
    binds: []const importsm.Binding,
    self: *Module,
    modules: std.StringHashMapUnmanaged(*Module) = .empty,
    walker: tw.Walker,
    /// A route file (RT3): its tree and names; its siblings are in the app directory.
    route: ?RouteHit = null,

    fn init(a: Allocator, io: Io, req: Request) !Analyzer {
        const self = try a.create(Module);
        self.* = try scanModule(a, req.path, req.text, true);
        const place = importsm.placeOf(a, io, req.path, req.text) catch importsm.Place{ .root = std.fs.path.dirname(req.path) orelse ".", .key = std.fs.path.stem(req.path) };
        var an: Analyzer = .{ .a = a, .io = io, .req = req, .root = place.root, .entry = place.entry, .key = place.key, .binds = &.{}, .self = self, .walker = .{ .a = a, .loader = .{ .ctx = undefined, .read = readFor, .sibling = siblingFor } } };
        // A route file (RT3): a component whose names are its `Model` fields, the layouts above
        // it, `params`, `route` and `nav` (scope.zig `routeDecl`), beside the app's modules.
        if (try routeHit(a, io, req)) |h| {
            an.route = h;
            an.root = h.app_dir;
            an.entry = app_pathm.of(a, io, h.app_dir) orelse an.entry;
            const f = h.file orelse return an;
            an.key = f.module;
            self.component = true;
            self.model = "Model";
            // Its imports and layouts are modules of the app directory (`root.users`).
            self.types.dir = h.app_dir;
            if (try scopem.routeDecl(a, req.text, f.route)) |decl| {
                self.fields = decl.binds;
                self.props = decl.props;
            }
        }
        an.binds = try importsm.bindingsOf(a, an.key, try importsm.scanTemplate(a, req.text));
        an.walker.root = an.root;
        // A package module (`core.Mod`) of a template: the packages of its app.
        if (an.read(try an.pathOf(an.entry))) |app| an.walker.packages = tw.appHeader(app);
        return an;
    }

    /// The type walk, with this analyzer as its loader.
    fn walk(an: *Analyzer) *tw.Walker {
        an.walker.loader.ctx = an;
        return &an.walker;
    }

    /// The path of `rel`, a path from the root.
    fn pathOf(an: *const Analyzer, rel: []const u8) Allocator.Error![]const u8 {
        if (rel.len == 0) return an.root;
        return if (std.mem.eql(u8, an.root, ".")) rel else std.fs.path.join(an.a, &.{ an.root, rel });
    }

    /// The path of the file of the module `key` with the extension `ext`, when it has a text.
    fn fileOf(an: *Analyzer, key: []const u8, ext: []const u8) ?[]const u8 {
        const path = an.pathOf(std.mem.concat(an.a, u8, &.{ key, ext }) catch return null) catch return null;
        return if (an.read(path) != null) path else null;
    }

    /// Where the file of the module `key` is defined, when there is one.
    fn start(an: *Analyzer, out: *std.ArrayList(Location), key: []const u8) Allocator.Error!void {
        for (std.enums.values(importsm.Kind)) |kind| if (an.fileOf(key, kind.ext())) |path| {
            return out.append(an.a, .{ .path = path, .range = rangeOf("", 0, 0) });
        };
    }

    /// The key of the module that the template calls `name`, null for one of a package.
    fn keyOf(an: *Analyzer, name: []const u8) ?[]const u8 {
        return importsm.resolve(an.a, an.key, an.binds, name) catch null;
    }

    /// The text of the template with the key `key`: scope.zig `Components`.
    fn componentFor(p: *anyopaque, key: []const u8) ?[]const u8 {
        const an: *Analyzer = @ptrCast(@alignCast(p));
        if (an.route) |h| if (h.tree.byModule(key)) |f| return f.src;
        return an.read(an.pathOf(std.mem.concat(an.a, u8, &.{ key, ".boink" }) catch return null) catch return null);
    }

    /// The role and names of the route file `name` of the tree (scope.zig `Components.route`).
    fn routeFor(p: *anyopaque, name: []const u8) ?gen.Route {
        const an: *Analyzer = @ptrCast(@alignCast(p));
        const h = an.route orelse return null;
        return if (h.tree.byModule(name)) |f| f.route else null;
    }

    fn readFor(p: *anyopaque, path: []const u8) ?[]const u8 {
        const an: *Analyzer = @ptrCast(@alignCast(p));
        return an.read(path);
    }

    /// A module that the type walk names: a template before a `.roc` file (`moduleIn`).
    fn siblingFor(p: *anyopaque, dir: []const u8, name: []const u8) ?*const tw.Mod {
        const an: *Analyzer = @ptrCast(@alignCast(p));
        const m = an.moduleIn(dir, name) orelse return null;
        return &m.types;
    }

    /// The text of `path`: an open buffer, else the file.
    fn read(an: *Analyzer, path: []const u8) ?[]const u8 {
        for (an.req.open) |d| if (std.mem.eql(u8, d.path, path)) return d.text;
        return Io.Dir.cwd().readFileAlloc(an.io, path, an.a, .limited(16 << 20)) catch null;
    }

    /// The module that the template calls `name` (`Counter`).
    fn module(an: *Analyzer, name: []const u8) ?*Module {
        const key = an.keyOf(name) orelse return null;
        return an.moduleIn(an.pathOf(importsm.dirOf(key)) catch return null, importsm.lastPart(key));
    }

    /// The module `name` of the directory `dir`: `Counter.boink`, else `Counter.roc`.
    fn moduleIn(an: *Analyzer, dir: []const u8, name: []const u8) ?*Module {
        const stem = if (std.mem.eql(u8, dir, ".")) name else std.fs.path.join(an.a, &.{ dir, name }) catch return null;
        if (an.modules.get(stem)) |m| return m;
        const m = an.a.create(Module) catch return null;
        // A route file of the tree (`RoutesLayout`, RT3), by its module name.
        const route = if (an.route) |h| if (std.mem.eql(u8, dir, an.root)) h.tree.byModule(name) else null else null;
        if (route) |f| {
            m.* = scanModule(an.a, an.pathOf(f.rel) catch return null, f.src, true) catch return null;
            m.types.dir = an.root;
        } else {
            const boink = std.mem.concat(an.a, u8, &.{ stem, ".boink" }) catch return null;
            if (an.read(boink)) |text| {
                m.* = scanModule(an.a, boink, text, true) catch return null;
            } else {
                const roc = std.mem.concat(an.a, u8, &.{ stem, ".roc" }) catch return null;
                const text = an.read(roc) orelse return null;
                m.* = scanModule(an.a, roc, text, false) catch return null;
            }
        }
        an.modules.put(an.a, stem, m) catch return null;
        return m;
    }

    /// The record fields of a type: an inline record, an alias of this module, of a
    /// sibling (`Mod.Name`) or of a package module (typewalk.zig).
    fn fieldsOf(an: *Analyzer, t: TypeRef) ?[]const FieldRef {
        return an.walk().fieldsOf(t);
    }

    /// The type of the items of a `List(T)`.
    fn itemType(an: *Analyzer, t: TypeRef) ?TypeRef {
        return an.walk().itemType(t);
    }
};

const aliasNamed = tw.aliasNamed;

/// The scripts of a template: boink's parser on the text up to the end of the
/// last `</script>`, so a broken markup after them still gives the model.
fn scanModule(a: Allocator, path: []const u8, src: []const u8, boink: bool) !Module {
    var m: Module = .{ .path = path, .src = src, .boink = boink };
    if (!boink) {
        // A Roc module: its aliases (column 0 and in type blocks) and column-0 names.
        const info = try parse.scanScript(a, src, .{ .start = 0, .end = @intCast(src.len) });
        m.types = try tw.scanMod(a, path, src, "");
        m.aliases = m.types.aliases;
        m.names = info.names;
        return m;
    }
    m.types = .{ .path = path, .src = src, .dir = std.fs.path.dirname(path) orelse "." };
    m.loads = loadsm.loadsOf(a, src) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Reported => &.{},
    };
    const last = std.mem.lastIndexOf(u8, src, "</script>") orelse return m;
    const head = src[0 .. last + "</script>".len];
    var d: diagm.Diag = .{ .gpa = a, .file = "", .src = head };
    var ps: parse.Parser = .{ .src = head, .gpa = a, .diag = &d, .check_indent = false };
    const file = ps.parseFile() catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Reported => return m,
    };
    m.scripts = file.scripts;
    var names: std.ArrayList(parse.Span) = .empty;
    var aliases: std.ArrayList(parse.Alias) = .empty;
    var imports: std.ArrayList([]const u8) = .empty;
    var infos: std.ArrayList(parse.ScriptInfo) = .empty;
    for (file.scripts) |s| {
        const info = try parse.scanScript(a, src, s.body);
        try infos.append(a, info);
        try names.appendSlice(a, info.names);
        try imports.appendSlice(a, info.imports);
        if (!s.module) {
            m.model = s.model;
            m.component = s.component;
            try aliases.appendSlice(a, info.aliases);
        }
    }
    // PU2 (SCRIPT_MODULE_DESIGN 4.3): the aliases of `<script public>` after the private ones.
    for (file.scripts, infos.items) |s, info| if (s.module) try aliases.appendSlice(a, info.aliases);
    m.names = names.items;
    m.aliases = aliases.items;
    m.types.aliases = aliases.items;
    m.types.imports = imports.items;
    m.arg_names = try gen.argNames(a, src, std.fs.path.stem(path), file.scripts, infos.items, &.{});
    if (aliasNamed(m.aliases, m.model)) |al| m.fields = (try parse.recordFields(a, al.body)) orelse &.{};
    if (m.component) if (aliasNamed(m.aliases, "Props")) |al| {
        m.props = (try parse.recordFields(a, al.body)) orelse &.{};
    };
    return m;
}

/// The offset of `piece`, a slice of `src`.
fn offsetIn(src: []const u8, piece: []const u8) ?u32 {
    const p = @intFromPtr(piece.ptr);
    const s = @intFromPtr(src.ptr);
    if (p < s or p + piece.len > s + src.len) return null;
    return @intCast(p - s);
}

// ---- the parse tree at a point, and the names in scope there ----

const Tree = struct {
    file: parse.File,
    src: []const u8,
    /// The point, in `src`.
    off: u32,
    /// `src` is the last text that parsed, not the buffer: offsets differ after
    /// the edit (`back`).
    stale: bool,
    prefix: u32 = 0,
    delta: i64 = 0,

    /// An offset of `src` in the buffer.
    fn back(t: Tree, off: u32) u32 {
        if (!t.stale or off < t.prefix) return off;
        return @intCast(@max(0, @as(i64, off) + t.delta));
    }
};

fn parseTree(a: Allocator, src: []const u8) ?parse.File {
    var d: diagm.Diag = .{ .gpa = a, .file = "", .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d, .check_indent = false };
    return ps.parseFile() catch null;
}

/// The tree for a point: the buffer's; the buffer with a `}` at the point
/// (a hole being typed); else the last text that parsed.
fn treeAt(a: Allocator, src: []const u8, good: ?[]const u8, off: u32) ?Tree {
    if (parseTree(a, src)) |f| return .{ .file = f, .src = src, .off = off, .stale = false };
    const patched = std.mem.concat(a, u8, &.{ src[0..off], "}", src[off..] }) catch return null;
    if (parseTree(a, patched)) |f| return .{ .file = f, .src = patched, .off = off, .stale = false };
    const g = good orelse return null;
    const f = parseTree(a, g) orelse return null;
    var p: usize = 0;
    while (p < g.len and p < src.len and g[p] == src[p]) p += 1;
    return .{
        .file = f,
        .src = g,
        .off = @intCast(@min(off, p)),
        .stale = true,
        .prefix = @intCast(p),
        .delta = @as(i64, @intCast(src.len)) - @as(i64, @intCast(g.len)),
    };
}

/// The names in scope at the point: the template's (scope.zig, the rules of 4.4,
/// one implementation with boink) and the model, props and fields the template adds,
/// with their types.
const Scope = struct {
    an: *Analyzer,
    tree: Tree,
    at: scopem.At = .{ .names = &.{}, .in_snippet = false, .in_select = false },
    /// How many slot arguments led to this scope (`argType`); a limit ends a cycle of components.
    depth: u8 = 0,

    fn init(an: *Analyzer, tree: ?Tree, src: []const u8, off: u32) Scope {
        var s: Scope = .{ .an = an, .tree = tree orelse .{ .file = .{ .scripts = &.{}, .nodes = &.{} }, .src = src, .off = off, .stale = false } };
        if (tree) |t| s.at = scopem.scopeAt(an.a, t.src, t.file.nodes, t.off) catch s.at;
        return s;
    }

    fn find(s: *const Scope, name: []const u8) ?scopem.Binding {
        return scopem.find(s.at, name);
    }

    /// What completion says of the binding `names[k]`.
    fn detailAt(s: *Scope, k: usize) []const u8 {
        const b = s.at.names[k];
        return switch (b.kind) {
            .item => if (s.typeAt(k)) |t| t.text else "item",
            .index => "U64, the index",
            .selected => "Bool: this item's key is the selected one",
            .param => if (b.ty.len > 0) b.ty else b.detail,
            .constant, .key, .value, .payload, .pattern => b.detail,
        };
    }

    /// The type of the binding `names[k]`: an item's is the item type of its
    /// `{#each}` source, `List(T)`, read with the names bound before it.
    fn typeAt(s: *Scope, k: usize) ?TypeRef {
        const b = s.at.names[k];
        if (b.kind == .param) {
            // P3a: a parameter of a snippet of the template has the type it declares.
            if (b.comp.len == 0 and b.ty.len > 0) return .{ .text = b.ty, .mod = &s.an.self.types };
            return s.argType(b);
        }
        if (b.kind != .item) return null;
        const x = b.each orelse return null;
        const path = leadingPath(s.an.a, x.src.span.text(s.tree.src)) orelse return null;
        const t = s.typeOfPathIn(path, k) orelse return null;
        return s.an.itemType(t);
    }

    /// The type of a slot argument (JF7), when the component gives a path: the type of
    /// that path in the component's scope at the render.
    fn argType(s: *Scope, b: scopem.Binding) ?TypeRef {
        if (b.comp.len == 0 or s.depth >= 8) return null;
        const an = s.an;
        const sa = (slotArg(an, b.comp, b.snippet, b.arg) catch return null) orelse return null;
        const sp = sa.arg orelse return null;
        const text = std.mem.trim(u8, sp.text(sa.mod.src), " \t\r\n");
        const path = leadingPath(an.a, text) orelse return null;
        if ((std.mem.join(an.a, ".", path) catch return null).len != text.len) return null;
        var req = an.req;
        req.path = sa.mod.path;
        req.text = sa.mod.src;
        req.good = null;
        const sub = an.a.create(Analyzer) catch return null;
        sub.* = Analyzer.init(an.a, an.io, req) catch return null;
        const off = sp.end - 1;
        var sc = Scope.init(sub, treeAt(an.a, req.text, null, off), req.text, off);
        sc.depth = s.depth + 1;
        return sc.typeOfPath(path);
    }

    /// The type of `a.b.c`, from the binding of `a` and the fields after it.
    fn typeOfPath(s: *Scope, path: []const []const u8) ?TypeRef {
        return s.typeOfPathIn(path, s.at.names.len);
    }

    /// `typeOfPath` with the template names `names[0..limit]`.
    fn typeOfPathIn(s: *Scope, path: []const []const u8, limit: usize) ?TypeRef {
        if (path.len == 0) return null;
        var t = s.typeOfName(path[0], limit) orelse return null;
        for (path[1..]) |seg| {
            const fs = s.an.fieldsOf(t) orelse return null;
            const f = for (fs) |f| {
                if (std.mem.eql(u8, f.field.name, seg)) break f;
            } else return null;
            t = .{ .text = f.field.ty, .mod = f.mod };
        }
        return t;
    }

    fn typeOfName(s: *Scope, name: []const u8, limit: usize) ?TypeRef {
        const self = s.an.self;
        var k = limit;
        while (k > 0) {
            k -= 1;
            if (std.mem.eql(u8, s.at.names[k].name, name)) return s.typeAt(k);
        }
        if (std.mem.eql(u8, name, "model") and !self.component) return .{ .text = self.model, .mod = &self.types };
        for (self.fields) |f| if (std.mem.eql(u8, f.name, name)) return .{ .text = f.ty, .mod = &self.types };
        for (self.props) |f| if (std.mem.eql(u8, f.name, name)) return .{ .text = f.ty, .mod = &self.types };
        return null;
    }
};

/// `todos` of `todos.keep_if(f)`, `row.tags` of `row.tags`: the names and
/// fields before a call.
fn leadingPath(a: Allocator, text: []const u8) ?[]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < text.len and std.ascii.isWhitespace(text[i])) i += 1;
    while (true) {
        const s = i;
        if (i >= text.len or !(std.ascii.isLower(text[i]) or text[i] == '_')) break;
        while (i < text.len and (std.ascii.isAlphanumeric(text[i]) or text[i] == '_')) i += 1;
        if (i < text.len and text[i] == '(') break; // a call ends the path
        out.append(a, text[s..i]) catch return null;
        if (i < text.len and text[i] == '.') i += 1 else break;
    }
    return if (out.items.len == 0) null else out.items;
}

/// The path before `off` in an expression, `todo.` of `{todo.ti`, and the
/// name being typed (`ti`).
const Before = struct { path: []const []const u8, partial_start: u32 };

fn pathBefore(a: Allocator, src: []const u8, start: usize, off: usize) Before {
    var p = off;
    while (p > start and isWord(src[p - 1])) p -= 1;
    const partial_start: u32 = @intCast(p);
    var segs: std.ArrayList([]const u8) = .empty;
    while (p > start and src[p - 1] == '.') {
        const e = p - 1;
        var b = e;
        while (b > start and (std.ascii.isAlphanumeric(src[b - 1]) or src[b - 1] == '_')) b -= 1;
        if (b == e) {
            segs.clearRetainingCapacity();
            segs.append(a, "") catch {}; // `f(x).`: a call's result, not a path
            break;
        }
        segs.append(a, src[b..e]) catch {};
        p = b;
    }
    std.mem.reverse([]const u8, segs.items);
    return .{ .path = segs.items, .partial_start = partial_start };
}

// ---- `<boink:listen>` ----

const listen_attrs = [_][2][]const u8{
    .{ "to", "to={events}: the `Js.Events` endpoint to listen to" },
    .{ "args", "args={value}: its arguments; a change starts the stream again (default `{}`)" },
    .{ "on", "on={|v| ...}: runs for each value of the stream" },
    .{ "onfail", "onfail={|err| ...}: runs once when the stream fails (`Failed(e)` or `JsErr(problem)`); without it the console says why" },
    .{ "onend", "onend={|_| ...}: runs once when the JavaScript ends the stream" },
};

// ---- `<boink:effect>` ----

const effect_attrs = [_][2][]const u8{
    .{ "run", "run={|io, w| ...}: a task, canceled and started again when a value it reads changes" },
    .{ "do", "do={|ctx| ...}: commands that end at once, run again when a value it reads changes" },
    .{ "at", "at={places}: the only places that the task of `run` can write" },
    .{ "key", "key={expr}: a Str that replaces the derived key" },
    .{ "name", "name=\"...\": the name of the task in traces" },
};

/// A parameter of the lambda of `run` or `do` in a `<boink:effect>`: `word` as `io`, the
/// writers or the `Cmd`. `at` is the offset of its name between the bars.
const EffectParam = struct { at: u32, kind: enum { io, writers, cmd } };

fn effectParam(src: []const u8, c: Context, word: []const u8) ?EffectParam {
    if (c != .expr or c.expr.owner != .attr or !std.mem.eql(u8, c.expr.tag, "boink:effect")) return null;
    const run = std.mem.eql(u8, c.expr.word, "run");
    if (!run and !std.mem.eql(u8, c.expr.word, "do")) return null;
    const p = parse.handlerParam(src, c.expr.start, src.len) orelse return null;
    if (std.mem.eql(u8, p.name.text(src), word)) return .{ .at = p.name.start, .kind = if (run) .io else .cmd };
    if (run) if (p.ctx) |w| if (std.mem.eql(u8, w.text(src), word)) return .{ .at = w.start, .kind = .writers };
    return null;
}

/// The text of `at={...}` in the `<boink:effect>` around `off`, or null.
fn effectPlaces(src: []const u8, off: usize) ?[]const u8 {
    var i = (std.mem.lastIndexOf(u8, src[0..off], "<boink:effect") orelse return null) + "<boink:effect".len;
    while (i < src.len and src[i] != '>') {
        if (src[i] == '{') {
            const e = balanced(src, i + 1, '}') orelse return null;
            if (std.mem.endsWith(u8, src[0..i], " at=") or std.mem.endsWith(u8, src[0..i], "\tat=") or std.mem.endsWith(u8, src[0..i], "\nat=")) return std.mem.trim(u8, src[i + 1 .. e], " \t\r\n");
            i = e + 1;
        } else i += 1;
    }
    return null;
}

fn effectParamHover(a: Allocator, scope: *Scope, src: []const u8, off: usize, word: []const u8, p: EffectParam) Allocator.Error![]const u8 {
    switch (p.kind) {
        .io => return std.fmt.allocPrint(a, "```roc\n{s} : Io({{}})\n```\nthe effects of the task: HTTP, sleep, time, child tasks. It has no model\n", .{word}),
        .cmd => return std.fmt.allocPrint(a, "```roc\n{s} : Cmd\n```\ncommands that end at once: port send, focus, dialog, scroll, log, delay, navigation. It starts no task and writes nothing\n", .{word}),
        .writers => {
            const places = effectPlaces(src, off) orelse return std.fmt.allocPrint(a, "`{s}`: the writers of `at`, but this effect has no `at`\n", .{word});
            // One path with no name gives a `Writer(T)`; else a record of writers.
            if (leadingPath(a, places)) |path| if ((try std.mem.join(a, ".", path)).len == places.len) if (scope.typeOfPath(path)) |t|
                return std.fmt.allocPrint(a, "```roc\n{s} : Writer({s})\n```\nwrites `{s}`, and nothing else\n", .{ word, std.mem.trim(u8, t.text, " \t\r\n"), places });
            return std.fmt.allocPrint(a, "`{s}`: the writers of `at={{{s}}}`, and nothing else\n", .{ word, places });
        },
    }
}

// ---- completion ----

/// CompletionItemKind of the protocol.
const K = struct {
    const method = 2;
    const function = 3;
    const field = 5;
    const variable = 6;
    const class = 7;
    const module = 9;
    const folder = 19;
    const property = 10;
    const keyword = 14;
    const snippet = 15;
    const constant = 21;
    const event = 23;
};

pub const Item = struct {
    label: []const u8,
    kind: u8,
    detail: []const u8 = "",
    insertText: ?[]const u8 = null,
};

pub fn complete(a: Allocator, io: Io, req: Request) Allocator.Error![]const Item {
    var an = try Analyzer.init(a, io, req);
    const src = req.text;
    const off = offsetOf(src, req.position);
    var out: std.ArrayList(Item) = .empty;
    switch (contextAt(req.schema, src, off)) {
        .none => {},
        .script => {
            if (try pathItems(&an, &out, off)) return out.items;
            try knownItems(&an, &out, off);
            try loadLineItems(&an, &out, off);
        },
        .tag_name => |t| {
            if (t.closing) {
                if (innermostOpen(req.schema, src, off, .tag)) |name| try out.append(a, .{ .label = name, .kind = K.property, .detail = "close the open element" });
                return out.items;
            }
            for (try siblingNames(&an)) |name| try out.append(a, .{ .label = name, .kind = K.class, .detail = "component" });
            for (req.schema.subs) |*x| try out.append(a, .{ .label = try std.fmt.allocPrint(a, "boink:{s}", .{x.word()}), .kind = K.class, .detail = x.doc });
            // No subscription, so not in `subs`; offered where pages have a head.
            if (std.mem.eql(u8, req.schema.name, "html")) try out.append(a, .{ .label = "boink:head", .kind = K.class, .detail = "`<meta>` and `<link>` for the `<head>` of a static render (`Html.head_of`)" });
        },
        .attr_name => |t| try attrItems(&an, &out, t.tag, src[@min(t.start, off)..off], off),
        .attr_value => |v| if (subOf(req.schema, v.tag)) |x| {
            // DV9: the events of `<boink:key>`.
            if (std.mem.eql(u8, v.name, "event"))
                for (x.key_events) |w| try out.append(a, .{ .label = w, .kind = K.constant, .detail = x.doc });
            if (x.check == .words and x.arg != null and std.mem.eql(u8, v.name, x.arg.?))
                for (x.words) |f| try out.append(a, .{ .label = f.name, .kind = K.constant, .detail = try std.mem.join(a, " or ", f.values) });
        } else if (req.schema.typedOf(v.tag, passArg(req.schema, v.name))) |t| {
            // A+ (T7): the allowed words of a typed attribute.
            for (t.words) |w| try out.append(a, .{ .label = w, .kind = K.constant, .detail = t.doc });
        },
        .block_word => |b| switch (b.sigil) {
            '#' => for ([_][2][]const u8{ .{ "if", "{#if cond}...{/if}" }, .{ "each", "{#each list as item (key)}...{/each}" }, .{ "key", "{#key value}...{/key}" }, .{ "await", "{#await task}...{:then v}...{:catch e}...{/await}" }, .{ "snippet", "{#snippet name(param)}...{/snippet}" }, .{ "match", "{#match value}{:case Pattern}...{/match}" } }) |w|
                try out.append(a, .{ .label = w[0], .kind = K.keyword, .detail = w[1] }),
            ':' => if (innermostOpen(req.schema, src, off, .block)) |name| if (std.mem.eql(u8, name, "await")) {
                try out.append(a, .{ .label = "then", .kind = K.keyword, .detail = "{:then value}" });
                try out.append(a, .{ .label = "catch", .kind = K.keyword, .detail = "{:catch error}" });
            } else if (std.mem.eql(u8, name, "match")) {
                try out.append(a, .{ .label = "case", .kind = K.keyword, .detail = "{:case Pattern} or {:case Pattern if cond}" });
            } else {
                try out.append(a, .{ .label = "else", .kind = K.keyword, .detail = "{:else}" });
                try out.append(a, .{ .label = "else if", .kind = K.keyword, .detail = "{:else if cond}" });
            } else {
                try out.append(a, .{ .label = "else", .kind = K.keyword, .detail = "{:else}" });
                try out.append(a, .{ .label = "else if", .kind = K.keyword, .detail = "{:else if cond}" });
            },
            '/' => {
                if (innermostOpen(req.schema, src, off, .block)) |name| {
                    try out.append(a, .{ .label = name, .kind = K.keyword, .detail = "close the open block" });
                } else for ([_][]const u8{ "if", "each", "key", "await", "snippet", "match" }) |w| try out.append(a, .{ .label = w, .kind = K.keyword });
            },
            '@' => for ([_][2][]const u8{ .{ "const", "{@const name = expr}" }, .{ "load", "{@load user, team} or {@load row = member(id)}: loads that this place keeps loaded" }, .{ "render", "{@render snippet(args)}, {@render Mod.view at path} or {@render e}: a view value, View({}), with the option key={k}" }, .{ "html", "{@html expr} (not yet in boink)" } }) |w|
                try out.append(a, .{ .label = w[0], .kind = K.keyword, .detail = w[1] }),
            else => {},
        },
        .expr => |x| {
            try exprItems(&an, &out, x.start, off, x.owner, x.word, x.tag, x.ty);
            // The attributes at the end of an `{#await}` header (AW3, RT14).
            if (inHeader(src, @intCast(off), "{#await")) {
                try out.append(a, .{ .label = "key", .kind = K.keyword, .detail = "key={expr}: a new key starts the task again" });
                try out.append(a, .{ .label = "delay", .kind = K.keyword, .detail = "delay={ms}: no pending part in the first ms, then at least ms" });
            }
        },
    }
    return out.items;
}

// ---- loads (docs/LOAD_DESIGN.md 2.10) ----

fn loadNamed(m: *const Module, name: []const u8) ?loadsm.Other {
    for (m.loads) |l| if (std.mem.eql(u8, l.name, name)) return l;
    return null;
}

/// The cache type of `t` (`Loaded(k, a, e)`), or null.
fn loadedArgs(t: []const u8) ?[]const u8 {
    const x = std.mem.trim(u8, t, " \t\r\n");
    const at = std.mem.indexOf(u8, x, "Loaded(") orelse return null;
    if (at > 0 and x[at - 1] != '.') return null;
    return x[at + "Loaded".len ..];
}

/// The type of the load `l`: `Loaded.Load(k, a, e)`, with the types of its cache.
fn loadType(scope: *Scope, l: loadsm.Other) Allocator.Error![]const u8 {
    const a = scope.an.a;
    var path: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, l.cache, '.');
    while (it.next()) |seg| try path.append(a, seg);
    const args = if (scope.typeOfPath(path.items)) |t| loadedArgs(t.text) else null;
    return std.fmt.allocPrint(a, "Loaded.Load{s}", .{args orelse "(..)"});
}

fn loadHover(scope: *Scope, l: loadsm.Other) Allocator.Error![]const u8 {
    const a = scope.an.a;
    const head = if (l.args.len > 0) try std.fmt.allocPrint(a, "{s}({s})", .{ l.name, l.args }) else l.name;
    return std.fmt.allocPrint(a, "```roc\n{s} : {s}\n```\na load on the cache `{s}`\n", .{ head, try loadType(scope, l), l.cache });
}

/// The body of the script whose tag ends at `gt`.
fn bodyAt(src: []const u8, gt: usize) parse.Span {
    return .{ .start = @intCast(gt + 1), .end = @intCast(std.mem.indexOfPos(u8, src, gt, "</script>") orelse src.len) };
}

/// The definition of the script around `off`: its tokens up to `off`, when it is `name = ..`.
const DefHead = struct {
    name: []const u8,
    /// The names between the bars.
    args: []const []const u8,
    /// The right side, up to the word at `off`.
    rhs: []const lex.Tok,
    /// The offset of the name.
    at: u32,
};

fn defHead(a: Allocator, text: []const u8, off: u32) Allocator.Error!?DefHead {
    const open = std.mem.lastIndexOf(u8, text[0..off], "<script") orelse return null;
    const gt = std.mem.indexOfScalarPos(u8, text, open, '>') orelse return null;
    const src = try parse.outdent(a, text, bodyAt(text, gt));
    const tag = src[open..gt];
    if (gt >= off or std.mem.indexOf(u8, tag, " public") != null or std.mem.indexOf(u8, tag, " module") != null) return null;
    if (std.mem.indexOf(u8, src[gt..off], "</script>") != null) return null;
    // Back to the line that starts the definition: a lower case word in column 0.
    var ls: usize = off;
    while (true) {
        while (ls > gt + 1 and src[ls - 1] != '\n') ls -= 1;
        if (ls < off and std.ascii.isLower(src[ls])) break;
        if (ls <= gt + 1 or (ls < off and std.ascii.isUpper(src[ls]))) return null;
        ls -= 1;
    }
    // The text up to `off` has open brackets: its tokens stay.
    var l: lex.Lexer = .{ .src = src, .gpa = a };
    _ = l.until(ls, off) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Unbalanced => {},
        else => return null,
    };
    const t = l.toks.items;
    if (t.len < 2 or t[0].kind != .lower or t[1].kind != .eq) return null;
    var h: usize = 2;
    var args: std.ArrayList([]const u8) = .empty;
    if (t.len > 2 and t[2].kind == .pipe) {
        h = 3;
        while (h < t.len and t[h].kind != .pipe) : (h += 1) if (t[h].kind == .lower) try args.append(a, src[t[h].start..t[h].end]);
        if (h == t.len) return null;
        h += 1;
    }
    var end = t.len;
    if (end > h and t[end - 1].kind == .lower and t[end - 1].end == off) end -= 1;
    return .{ .name = src[t[0].start..t[0].end], .args = args.items, .rhs = t[h..end], .at = t[0].start };
}

/// Is `n` a field, a bind or a prop of the template (also `root`, `params`)?
fn isTemplateName(m: *const Module, n: []const u8) bool {
    for ([_][]const parse.Field{ m.fields, m.props }) |fs| for (fs) |f| if (std.mem.eql(u8, f.name, n)) return true;
    return false;
}

/// A `Loaded` value, or a record that holds one (`root`).
fn holdsCache(scope: *Scope, t: TypeRef) bool {
    if (loadedArgs(t.text) != null) return true;
    const fs = scope.an.fieldsOf(t) orelse return false;
    for (fs) |f| if (loadedArgs(f.field.ty) != null) return true;
    return false;
}

/// Completion in a load line `name = cache.at(key).from(body)`: the caches, `at` and `from`, the
/// names of the template and the loads in the key, and the script's names in the body.
fn loadLineItems(an: *Analyzer, out: *std.ArrayList(Item), off: u32) !void {
    const a = an.a;
    const src = an.req.text;
    const self = an.self;
    const d = (try defHead(a, src, off)) orelse return;
    const rhs = d.rhs;
    if (rhs.len > 0 and (rhs[0].kind != .lower or !isTemplateName(self, src[rhs[0].start..rhs[0].end]))) return;
    var scope = Scope.init(an, null, src, off);
    // The calls that are open at the point, and the one that the last `)` closed.
    var open: std.ArrayList([]const u8) = .empty;
    var closed: []const u8 = "";
    for (rhs, 0..) |t, i| switch (t.kind) {
        .lparen, .lbrace, .lbrack => try open.append(a, if (t.kind == .lparen and i >= 2 and rhs[i - 2].kind == .dot) src[rhs[i - 1].start..rhs[i - 1].end] else ""),
        .rparen, .rbrace, .rbrack => closed = open.pop() orelse "",
        else => {},
    };
    var in_key = false;
    for (open.items) |w| {
        if (std.mem.eql(u8, w, "from")) {
            if (rhs[rhs.len - 1].kind == .dot) return;
            for (d.args) |x| try out.append(a, .{ .label = x, .kind = K.variable, .detail = "argument of the load's key" });
            for (self.names) |n| {
                const name = n.text(self.src);
                if (std.mem.eql(u8, name, d.name) or loadNamed(self, name) != null) continue;
                try out.append(a, .{ .label = name, .kind = K.function, .detail = annotation(self.src, n) });
            }
            return;
        }
        in_key = in_key or std.mem.eql(u8, w, "at");
    }
    // The path of names before a `.` at the point.
    var path: std.ArrayList([]const u8) = .empty;
    const dot = rhs.len > 0 and rhs[rhs.len - 1].kind == .dot;
    if (dot) {
        if (rhs.len >= 2 and rhs[rhs.len - 2].kind == .rparen) {
            if (!in_key and std.mem.eql(u8, closed, "at")) try out.append(a, .{ .label = "from", .kind = K.method, .detail = "from(load!): the function that loads a key" });
            return;
        }
        var i = rhs.len - 1;
        while (i >= 1 and rhs[i - 1].kind == .lower) {
            try path.insert(a, 0, src[rhs[i - 1].start..rhs[i - 1].end]);
            if (i < 2 or rhs[i - 2].kind != .dot) break;
            i -= 2;
        }
        if (path.items.len == 0) return;
    }
    if (in_key) {
        if (dot) {
            if (path.items.len == 1) if (loadNamed(self, path.items[0]) != null) {
                for ([_][]const u8{ "ready", "map", "loading", "problem", "key" }) |w| try out.append(a, .{ .label = w, .kind = K.method, .detail = "of a load" });
                return;
            };
            const fs = an.fieldsOf(scope.typeOfPath(path.items) orelse return) orelse return;
            for (fs) |f| try out.append(a, .{ .label = f.field.name, .kind = K.field, .detail = f.field.ty });
            return;
        }
        for (d.args) |x| try out.append(a, .{ .label = x, .kind = K.variable, .detail = "argument of the load's key" });
        for (self.loads) |l| if (!std.mem.eql(u8, l.name, d.name))
            try out.append(a, .{ .label = l.name, .kind = K.variable, .detail = try std.fmt.allocPrint(a, "{s}, a load", .{try loadType(&scope, l)}) });
        for (self.fields) |f| try out.append(a, .{ .label = f.name, .kind = K.field, .detail = f.ty });
        for (self.props) |f| try out.append(a, .{ .label = f.name, .kind = K.property, .detail = f.ty });
        return;
    }
    // The cache: `users`, `root.users`, then `.at`.
    if (dot) {
        const t = scope.typeOfPath(path.items) orelse return;
        if (loadedArgs(t.text) != null) return out.append(a, .{ .label = "at", .kind = K.method, .detail = "at(key): the key of the load" });
        const fs = an.fieldsOf(t) orelse return;
        for (fs) |f| if (loadedArgs(f.field.ty) != null) try out.append(a, .{ .label = f.field.name, .kind = K.field, .detail = f.field.ty });
        return;
    }
    if (rhs.len > 0) return;
    for ([_][]const parse.Field{ self.fields, self.props }) |fs| for (fs) |f| {
        const t = scope.typeOfPath(&.{f.name}) orelse continue;
        if (holdsCache(&scope, t)) try out.append(a, .{ .label = f.name, .kind = K.field, .detail = f.ty });
    };
}

// ---- the known names (docs/SCRIPT_MODULE_DESIGN.md 3) ----

/// The role of the template, which gives its known names.
fn roleOf(an: *const Analyzer) knownm.Role {
    if (an.route) |h| if (h.file) |f| return switch (f.route.role) {
        .page => .page,
        .layout => if (f.route.layouts.len == 0) .root_layout else .layout,
    };
    return if (an.self.component) .component else .app;
}

/// The type of a known value in a role, as the design's table writes it.
fn knownType(role: knownm.Role, name: []const u8) []const u8 {
    const eq = std.mem.eql;
    if (eq(u8, name, "init!")) return "Str, Ctx(Model) => Model";
    if (eq(u8, name, "guard")) return "Params, Layouts -> [Show, Redirect(Route)]";
    if (eq(u8, name, "screen")) return "Mobile.Screen";
    if (eq(u8, name, "pages")) return "List(Params)";
    if (eq(u8, name, "tabs")) return "List(Mobile.Tab(Route))";
    return switch (role) {
        .page => "Params -> Model",
        .root_layout => "Str -> Model",
        else => "{} -> Model",
    };
}

/// At the start of a line of a script: the known names of the role that it does not define.
/// `<script public>` has no known types.
fn knownItems(an: *Analyzer, out: *std.ArrayList(Item), off: u32) !void {
    const a = an.a;
    const src = an.req.text;
    var ls: usize = off;
    while (ls > 0 and src[ls - 1] != '\n') ls -= 1;
    const open = std.mem.lastIndexOf(u8, src[0..off], "<script") orelse return;
    const gt = std.mem.indexOfScalarPos(u8, src, open, '>') orelse return;
    const tag = src[open..gt];
    var ws: usize = ls;
    while (ws < off and (src[ws] == ' ' or src[ws] == '\t')) ws += 1;
    // A script with no code yet has no indentation.
    if (parse.indentOf(src, bodyAt(src, gt))) |i| if (!std.mem.eql(u8, i.text(src), src[ls..ws])) return;
    for (src[ws..off]) |c| if (!isWord(c) and c != '!') return;
    const public = std.mem.indexOf(u8, tag, " public") != null or std.mem.indexOf(u8, tag, " module") != null;
    const role = roleOf(an);
    const names = knownm.table.get(role);
    values: for (names.values) |v| {
        for (an.self.names) |n| if (std.mem.eql(u8, n.text(an.self.src), v)) continue :values;
        try out.append(a, .{ .label = v, .kind = K.function, .detail = try std.fmt.allocPrint(a, "{s} (boink reads it: {s})", .{ knownType(role, v), role.label() }) });
    }
    if (public) return;
    for (names.types) |t| {
        if (aliasNamed(an.self.aliases, t) != null) continue;
        try out.append(a, .{ .label = t, .kind = K.class, .detail = try std.fmt.allocPrint(a, "a record alias whose fields boink reads ({s})", .{role.label()}) });
    }
}

/// The hover of a known name that the script defines: that it is public, and why.
fn knownHover(an: *Analyzer, ws: u32, we: u32) !?struct { md: []const u8, end: u32 } {
    const a = an.a;
    const src = an.req.text;
    if (ws == we or (ws > 0 and src[ws - 1] == '.')) return null;
    const end: u32 = if (we < src.len and src[we] == '!') we + 1 else we;
    const name = src[ws..end];
    const role = roleOf(an);
    if (knownm.isValue(role, name)) {
        for (an.self.names) |n| {
            if (std.mem.eql(u8, n.text(an.self.src), name)) break;
        } else return null;
        return .{ .md = try std.fmt.allocPrint(a, "`{s}` is public: boink knows the name ({s}).\n\n```roc\n{s} : {s}\n```\n", .{ name, role.label(), name, knownType(role, name) }), .end = end };
    }
    if (!knownm.isType(role, name, an.self.model) or aliasNamed(an.self.aliases, name) == null) return null;
    return .{ .md = try std.fmt.allocPrint(a, "`{s}` is a type that boink reads ({s}): it goes in `<script lang=\"roc\">`.\n", .{ name, role.label() }), .end = end };
}

/// The parameter of the handler whose braces start at `start` (`|e|`, docs/TEMPLATES_DESIGN.md
/// 4.5), when `off` is after it; null for `|_|`, no parameter, or a point in the bars. Read
/// from the text with `parse.handlerParam`, as boink reads it.
fn paramAt(src: []const u8, start: u32, off: usize) ?[]const u8 {
    const p = parse.handlerParam(src, start, src.len) orelse return null;
    if (off < p.body) return null;
    const name = p.name.text(src);
    return if (std.mem.eql(u8, name, "_")) null else name;
}

/// The handler's `Ctx` parameter (`ctx` of `|e, ctx|`, docs/TEMPLATES_DESIGN.md 4.5.1), when
/// `off` is after the bars; null for none or `_`.
fn ctxParamAt(src: []const u8, start: u32, off: usize) ?[]const u8 {
    const p = parse.handlerParam(src, start, src.len) orelse return null;
    if (off < p.body) return null;
    const c = p.ctx orelse return null;
    const name = c.text(src);
    return if (std.mem.eql(u8, name, "_")) null else name;
}

/// What hover and completion say of a handler's `Ctx` parameter.
const ctx_detail = "the handler's Ctx (effects, tasks, replies); in an {#each} item, the item's";

/// The type and meaning of a handler's parameter on `tag`: a subscription's own (schema
/// `value_type` and `doc`, A9: `F64` in `<boink:frame>`), a typed event's (`.event_values`,
/// KE1: `Html.KeyEvent` of `onkeydown`), else the event data text.
fn eventDetail(a: Allocator, sc: *const schemam.Schema, tag: []const u8, ty: []const u8, attr: []const u8) ![]const u8 {
    // A path read first: `on|data.text` of `<boink:window>` is the type of its use (web-apis 3.7).
    if (gen.selectorIn(sc, tag, attr)) |v| return std.fmt.allocPrint(a, "`{s}` of <{s}>, with the type of its use", .{ v, tag });
    if (subOf(sc, tag)) |x| if (x.stream) {
        for (listen_attrs) |w| if (std.mem.eql(u8, w[0], attr)) return w[1];
    };
    if (subOf(sc, tag)) |x| if (x.value.len > 0 or x.persist) return std.fmt.allocPrint(a, "{s}, the event of <{s}>: {s}", .{ x.value_type, tag, x.doc });
    if (typedEvent(sc, tag, ty, attr)) |t| return std.fmt.allocPrint(a, "{s}, {s}", .{ t.value_type, t.doc });
    return "Str, the event data";
}

/// The type of a handler's parameter on `tag`: a subscription's, a typed event's, `_` for a value
/// of a custom element (Roc finds it), else `Str`.
fn eventType(sc: *const schemam.Schema, tag: []const u8, ty: []const u8, attr: []const u8) []const u8 {
    if (gen.selectorIn(sc, tag, attr) != null) return "_";
    if (subOf(sc, tag)) |x| return x.value_type;
    if (typedEvent(sc, tag, ty, attr)) |t| return t.value_type;
    return "Str";
}

/// The typed event (KE1) of the handler attribute `attr` (`onkeydown`, `onkeydown|shape`)
/// on an element (not a `<boink:*>` subscription).
fn typedEvent(sc: *const schemam.Schema, tag: []const u8, ty: []const u8, attr: []const u8) ?*const schemam.EventValue {
    if (std.mem.startsWith(u8, tag, "boink:") or !std.mem.startsWith(u8, attr, "on")) return null;
    const name = attr[2..];
    const end = std.mem.indexOfScalar(u8, name, '|') orelse name.len;
    // FM10: a checkbox's `onchange` is a `Bool`: the entry for the element's `type`.
    return sc.eventValueOn(name[0..end], tag, &.{.{ .attr = "type", .text = ty }});
}

/// The fields after `param.` or `param.mods.` of a typed event: name, type, doc.
const TypedField = struct { name: []const u8, ty: []const u8, doc: []const u8 };
fn typedFields(a: Allocator, t: *const schemam.EventValue, rest: []const []const u8) ?[]const TypedField {
    var out: std.ArrayList(TypedField) = .empty;
    if (rest.len == 0) {
        for (t.fields) |f| out.append(a, .{ .name = f.name, .ty = f.ty, .doc = f.doc }) catch return null;
        return out.items;
    }
    if (rest.len != 1) return null;
    const f = t.field(rest[0]) orelse return null;
    if (f.subfields.len == 0) return null;
    for (f.subfields) |x| out.append(a, .{ .name = x.name, .ty = x.ty, .doc = x.doc }) catch return null;
    return out.items;
}

/// The arg of a pass prefix (`bg` of `hover:bg`), else the name.
fn passArg(sc: *const schemam.Schema, name: []const u8) []const u8 {
    const colon = std.mem.indexOfScalar(u8, name, ':') orelse return name;
    return if (sc.isPass(name[0..colon])) name[colon + 1 ..] else name;
}

/// The schema entry of a `<boink:kind>` tag.
fn subOf(sc: *const schemam.Schema, tag: []const u8) ?*const schemam.Sub {
    if (!std.mem.startsWith(u8, tag, "boink:")) return null;
    return sc.sub(tag["boink:".len..]);
}

/// `typed`: the attribute name before the point. After `in:` the items are the kinds of the
/// `static` directive, after `in:css|` its modifiers (D3); else the directives and events.
fn attrItems(an: *Analyzer, out: *std.ArrayList(Item), tag: []const u8, typed: []const u8, off: u32) !void {
    const a = an.a;
    const sc = an.req.schema;
    if (tag.len > 0 and std.ascii.isUpper(tag[0])) {
        const m = an.module(tag) orelse return;
        // CB1: a `bind:` for each bindable prop (`Binds`, the component's fields), then the props.
        for (m.fields) |f| try out.append(a, .{ .label = try std.fmt.allocPrint(a, "bind:{s}", .{f.name}), .kind = K.property, .detail = try std.fmt.allocPrint(a, "{s}, a bindable prop of {s}: a path it reads and writes", .{ f.ty, tag }) });
        for (m.props) |p| try out.append(a, .{ .label = p.name, .kind = K.property, .detail = p.ty });
        return;
    }
    // `<boink:head>` has no attributes.
    if (std.mem.eql(u8, tag, "boink:head")) return;
    if (std.mem.startsWith(u8, tag, "boink:")) {
        // The argument attribute, `key` of the task node, then the handler `on`.
        if (subOf(sc, tag)) |x| {
            // `<boink:title>text</boink:title>` has no attributes (RT10).
            if (x.text) return;
            // `<boink:leave when={...} holds={Path} />` has no handler (RT11).
            if (x.leave) {
                try out.append(a, .{ .label = "when", .kind = K.property, .detail = "Bool: leaving asks first while it is true" });
                try out.append(a, .{ .label = "holds", .kind = K.property, .detail = "Path (the default), Query or Fragment: the finest part of the URL whose change counts as leaving" });
                return;
            }
            // `<boink:persist stored={...} bind:value={...} onproblem={|p| ...} />` (ST8).
            if (x.persist) {
                try out.append(a, .{ .label = "stored", .kind = K.property, .detail = "Stored(a): the key that keeps the value (`Stored.local(name, codec)`)" });
                try out.append(a, .{ .label = "bind:value", .kind = K.keyword, .detail = "a model path of type a: read at mount, stored after each change" });
                try out.append(a, .{ .label = "onproblem", .kind = K.event, .detail = "handler: `|p|` (a `Stored.Problem`), then statements; `Stored.describe(p)` words it" });
                return;
            }
            // `<boink:listen>`: a JS stream.
            if (x.stream) {
                for (listen_attrs) |w| try out.append(a, .{ .label = w[0], .kind = if (std.mem.startsWith(u8, w[0], "on")) K.event else K.property, .detail = w[1] });
                return;
            }
            // `<boink:effect>` (docs/EFFECT_DESIGN.md 4): its attributes, and no `on`.
            if (x.task) {
                for (effect_attrs) |w| try out.append(a, .{ .label = w[0], .kind = K.property, .detail = w[1] });
                return;
            }
            if (x.arg) |n| try out.append(a, .{ .label = n, .kind = K.property });
            if (x.key_names.len > 0) try out.append(a, .{ .label = "keys", .kind = K.property, .detail = if (x.key_list) "shortcuts, split by commas: mod+k, mod+shift+p" else "a shortcut: ctrl+shift+s, escape" });
            if (x.key_list) try out.append(a, .{ .label = "repeat", .kind = K.property, .detail = "a shortcut runs on a key repeat too" });
        }
        try out.append(a, .{ .label = "on", .kind = K.event });
        return;
    }
    if (std.mem.indexOfScalar(u8, typed, ':')) |colon| if (sc.directive(typed[0..colon])) |d| if (d.form == .static) {
        if (std.mem.lastIndexOfScalar(u8, typed, '|')) |bar| {
            for (d.mods) |m| try out.append(a, .{ .label = try std.fmt.allocPrint(a, "{s}{s}", .{ typed[0 .. bar + 1], m.name }), .kind = K.keyword, .detail = m.doc });
        } else {
            // The arg set, then the `<script>` functions that give the engine's type (E5,
            // docs/ANIMATION_ENGINES.md 5.1); a script name shadows a built-in of its name.
            const user = try userKinds(a, an.self, d);
            for (sc.argsOf(d)) |x| {
                const shadow = for (user) |u| {
                    if (std.mem.eql(u8, u.name, x.name)) break u;
                } else null;
                try out.append(a, .{ .label = try std.fmt.allocPrint(a, "{s}:{s}", .{ d.prefix, x.name }), .kind = if (shadow != null) K.function else K.constant, .detail = if (shadow) |u| u.detail else x.doc });
            }
            for (user) |u| if (sc.argOf(d, u.name) == null)
                try out.append(a, .{ .label = try std.fmt.allocPrint(a, "{s}:{s}", .{ d.prefix, u.name }), .kind = K.function, .detail = u.detail });
        }
        return;
    };
    // A closed vocabulary (the native targets): the attributes of the element, then those of every element.
    if (sc.closed) if (sc.element(tag)) |e| for ([_][]const []const u8{ e.attrs, sc.attributes }) |names| for (names) |n|
        try out.append(a, .{ .label = n, .kind = K.property, .detail = if (sc.typedOf(tag, n)) |t| t.doc else "" });
    // The directives of the schema: a `bind` entry gives one item per bound name. A directive
    // with `place = each_item_root` (D5) only in the start tag of a keyed each item's root.
    const root = itemRootAt(a, an.req, off);
    for (sc.directives) |d| if (d.place != .each_item_root or root) switch (d.form) {
        // One item per name: a name with entries for some tags (DVUI `slider`) or a `when` (HTML
        // `bind:group`) once. A `refuse` entry is not a binding: no item.
        .bind => for (sc.bind, 0..) |b, k| if (b.refuse.len == 0) {
            for (sc.bind[0..k]) |c| {
                if (c.refuse.len == 0 and std.mem.eql(u8, c.name, b.name)) break;
            } else try out.append(a, .{ .label = try std.fmt.allocPrint(a, "{s}:{s}", .{ d.prefix, b.name }), .kind = K.keyword, .detail = b.doc });
        },
        .hole => try out.append(a, .{ .label = try std.fmt.allocPrint(a, "{s}:", .{d.prefix}), .kind = K.keyword, .detail = d.doc }),
        .static => try out.append(a, .{ .label = try std.fmt.allocPrint(a, "{s}:", .{d.prefix}), .kind = K.keyword, .detail = try std.fmt.allocPrint(a, "{s} ({s})", .{ d.doc, d.call }) }),
    };
    for (sc.events) |e|
        try out.append(a, .{ .label = try std.fmt.allocPrint(a, "on{s}", .{e}), .kind = K.event, .detail = "handler: `|e|` (or `|_|`), then statements (`path = expr`, `drop(x)`, `if`), modes |shape |full" });
}

const UserKind = struct { name: []const u8, detail: []const u8 };

/// The names of the template's scripts whose annotation gives the type of `d`'s module
/// (`spin : {} -> Anim` for `html.Anim`), once each, with the annotation as the detail.
fn userKinds(a: Allocator, m: *const Module, d: *const schemam.Directive) ![]const UserKind {
    const ty = d.module[if (std.mem.lastIndexOfScalar(u8, d.module, '.')) |k| k + 1 else 0..];
    var out: std.ArrayList(UserKind) = .empty;
    if (ty.len == 0) return out.items;
    for (m.names) |n| {
        const ann = annotation(m.src, n);
        const arrow = std.mem.lastIndexOf(u8, ann, "->") orelse continue;
        if (!std.mem.eql(u8, std.mem.trim(u8, ann[arrow + 2 ..], " \t"), ty)) continue;
        for (out.items) |u| {
            if (std.mem.eql(u8, u.name, n.text(m.src))) break;
        } else try out.append(a, .{ .name = n.text(m.src), .detail = try std.fmt.allocPrint(a, "{s} (<script>)", .{std.mem.trim(u8, ann, " \t")}) });
    }
    return out.items;
}

/// The start tag at `off` is that of the root element of a keyed each item (the place of a
/// directive with `place = each_item_root`, gen.zig `checkMods`): the last element that
/// opens before the point is the one element of a keyed each's body.
fn itemRootAt(a: Allocator, req: Request, off: u32) bool {
    const t = treeAt(a, req.text, req.good, off) orelse return false;
    var best: struct { open: u32 = 0, root: bool = false } = .{};
    const W = struct {
        fn walk(src: []const u8, nodes: []const parse.Node, items: bool, at: u32, b: anytype) void {
            const root = if (items) gen.itemRoot(src, nodes) else null;
            for (nodes, 0..) |n, k| switch (n) {
                .element => |el| {
                    if (el.open >= at) return;
                    b.* = .{ .open = el.open, .root = root == k };
                    walk(src, el.kids, false, at, b);
                },
                .if_ => |x| {
                    for (x.arms) |arm| walk(src, arm.body, false, at, b);
                    if (x.else_) |e| walk(src, e, false, at, b);
                },
                .each => |x| {
                    walk(src, x.body, x.key != null, at, b);
                    if (x.else_) |e| walk(src, e, false, at, b);
                },
                .key => |x| walk(src, x.body, false, at, b),
                .snippet => |x| walk(src, x.body, false, at, b),
                .await_ => |x| {
                    walk(src, x.pending, false, at, b);
                    if (x.then_) |pt| walk(src, pt.body, false, at, b);
                    if (x.catch_) |pt| walk(src, pt.body, false, at, b);
                },
                .match_ => |x| for (x.cases) |cs| walk(src, cs.body, false, at, b),
                .text, .expr, .const_, .render => {},
            };
        }
    };
    W.walk(t.src, t.file.nodes, false, t.off, &best);
    return best.root;
}

/// In `{#snippet name(a, r : Ro|`: `off` is in the type of a parameter (after a `:` at the depth of
/// the parameters, before the next comma at that depth).
fn inSnippetType(src: []const u8, start: u32, off: usize) bool {
    var depth: usize = 0;
    var typed = false;
    for (src[start..@min(off, src.len)]) |c| switch (c) {
        '(', '[', '{' => depth += 1,
        ')', ']', '}' => depth -|= 1,
        ',' => if (depth == 1) {
            typed = false;
        },
        ':' => if (depth == 1) {
            typed = true;
        },
        else => {},
    };
    return typed and depth >= 1;
}

const builtin_types = [_][]const u8{ "Str", "Bool", "U8", "U16", "U32", "U64", "U128", "I8", "I16", "I32", "I64", "I128", "F32", "F64", "Dec", "List", "Dict", "Set", "Try" };

/// The type names that the type walk knows: the builtins, the aliases and nominal types of the
/// script and of the model module, and the modules that the script imports.
fn typeItems(an: *Analyzer, out: *std.ArrayList(Item)) !void {
    const a = an.a;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    for (builtin_types) |n| {
        _ = try seen.getOrPut(a, n);
        try out.append(a, .{ .label = n, .kind = K.class, .detail = "builtin type" });
    }
    for (an.self.aliases) |al| if (!(try seen.getOrPut(a, al.name)).found_existing)
        try out.append(a, .{ .label = al.name, .kind = K.class, .detail = al.body });
    for (an.self.types.nominal) |n| if (!(try seen.getOrPut(a, n)).found_existing)
        try out.append(a, .{ .label = n, .kind = K.class, .detail = "type of the script" });
    for (an.self.types.imports) |im| {
        var it = std.mem.tokenizeAny(u8, im, " \t");
        _ = it.next();
        const full = it.next() orelse continue;
        const name = if (std.mem.lastIndexOfScalar(u8, full, '.')) |d| full[d + 1 ..] else full;
        if (name.len > 0 and std.ascii.isUpper(name[0]) and !(try seen.getOrPut(a, name)).found_existing)
            try out.append(a, .{ .label = name, .kind = K.module, .detail = im });
    }
}

fn exprItems(an: *Analyzer, out: *std.ArrayList(Item), start: u32, off: u32, owner: Owner, word: []const u8, tag: []const u8, ty: []const u8) !void {
    const a = an.a;
    const src = an.req.text;
    // WN2: in the braces of `lazy={{ ... }}` of an `{#each}` header: its options.
    if (owner == .block and std.mem.eql(u8, word, "each") and inLazyOptions(src, start, off)) {
        for ([_][2][]const u8{
            .{ "initial", "initial: N, the rows mounted before the host knows the layout, and on a host with no layout (default 50)" },
            .{ "overscan", "overscan: N, the rows mounted past each edge of the view (default 4)" },
            .{ "stripe", "stripe: N, the host keeps :nth-child(An+B) true for each A that divides N (default 2)" },
            .{ "count", "count: EXPR, a paged list: the number of places; the list holds one page" },
            .{ "offset", "offset: EXPR, a paged list: the place of the first item of the page (default 0)" },
            .{ "placeholder", "placeholder: NAME, a paged list: the constant item of a place outside the page" },
        }) |w| try out.append(a, .{ .label = w[0], .kind = K.property, .detail = w[1] });
        return;
    }
    // P3a (TS5): after the `:` of a parameter of a `{#snippet}`: the type names in scope.
    if (owner == .block and std.mem.eql(u8, word, "snippet") and inSnippetType(src, start, off)) return typeItems(an, out);
    const before = pathBefore(a, src, start, off);
    const tree = treeAt(a, src, an.req.good, off);
    var scope = Scope.init(an, tree, src, off);
    if (before.path.len > 0) {
        if (before.path[0].len == 0) return; // after a call: Roc's business
        // KE1: `e.` and `e.mods.` of a typed event, from the schema.
        if (owner == .attr) if (typedEvent(an.req.schema, tag, ty, word)) |te| if (paramAt(src, start, off)) |p| if (std.mem.eql(u8, p, before.path[0])) {
            const fs = typedFields(a, te, before.path[1..]) orelse return;
            for (fs) |f| try out.append(a, .{ .label = f.name, .kind = K.field, .detail = try std.fmt.allocPrint(a, "{s}, {s}", .{ f.ty, f.doc }) });
            return;
        };
        const t = scope.typeOfPath(before.path) orelse return;
        const fs = an.fieldsOf(t) orelse return;
        for (fs) |f| try out.append(a, .{ .label = f.field.name, .kind = K.field, .detail = f.field.ty });
        return;
    }
    // Names in scope, innermost first.
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var k = scope.at.names.len;
    while (k > 0) {
        k -= 1;
        const b = scope.at.names[k];
        if ((try seen.getOrPut(a, b.name)).found_existing) continue;
        try out.append(a, .{ .label = b.name, .kind = switch (b.kind) {
            .constant, .key => K.constant,
            else => K.variable,
        }, .detail = scope.detailAt(k) });
    }
    const self = an.self;
    for (self.fields) |f| if (!(try seen.getOrPut(a, f.name)).found_existing)
        try out.append(a, .{ .label = f.name, .kind = K.field, .detail = try std.fmt.allocPrint(a, "{s} (field of {s})", .{ f.ty, self.model }) });
    for (self.props) |f| if (!(try seen.getOrPut(a, f.name)).found_existing)
        try out.append(a, .{ .label = f.name, .kind = K.property, .detail = try std.fmt.allocPrint(a, "{s} (prop)", .{f.ty}) });
    if (!self.component and !scope.at.in_snippet) try out.append(a, .{ .label = "model", .kind = K.variable, .detail = self.model });
    // The parameters of `run` and `do` of a `<boink:effect>`.
    if (owner == .attr and std.mem.eql(u8, tag, "boink:effect")) if (parse.handlerParam(src, start, src.len)) |p| if (off >= p.body) {
        const run = std.mem.eql(u8, word, "run");
        if (run or std.mem.eql(u8, word, "do")) {
            const first = p.name.text(src);
            if (!(try seen.getOrPut(a, first)).found_existing) try out.append(a, .{ .label = first, .kind = K.variable, .detail = if (run) "Io({})" else "Cmd" });
            if (run) if (p.ctx) |w| if (!(try seen.getOrPut(a, w.text(src))).found_existing) try out.append(a, .{ .label = w.text(src), .kind = K.variable, .detail = "the writers of `at`" });
        }
    };
    const handler = owner == .attr and std.mem.startsWith(u8, word, "on");
    if (handler) {
        if (paramAt(src, start, off)) |p| if (!(try seen.getOrPut(a, p)).found_existing)
            try out.append(a, .{ .label = p, .kind = K.variable, .detail = try eventDetail(a, an.req.schema, tag, ty, word) });
        if (ctxParamAt(src, start, off)) |c| if (!(try seen.getOrPut(a, c)).found_existing)
            try out.append(a, .{ .label = c, .kind = K.variable, .detail = try std.fmt.allocPrint(a, "Ctx({s}), {s}", .{ self.model, ctx_detail }) });
        if (scope.at.in_select) try out.append(a, .{ .label = "select", .kind = K.keyword, .detail = "select this item" });
        for (scope.at.names) |b| if (b.kind == .item) {
            try out.append(a, .{ .label = "drop", .kind = K.function, .detail = "drop(item): remove an {#each} item" });
            break;
        };
    }
    if (scope.at.in_snippet) return;
    for (self.names) |n| {
        const name = n.text(self.src);
        if ((try seen.getOrPut(a, name)).found_existing) continue;
        if (loadNamed(self, name)) |l| {
            try out.append(a, .{ .label = name, .kind = K.variable, .detail = try std.fmt.allocPrint(a, "{s}, a load", .{try loadType(&scope, l)}) });
        } else try out.append(a, .{ .label = name, .kind = K.function, .detail = annotation(self.src, n) });
    }
    if (owner == .block and std.mem.eql(u8, word, "render")) {
        if (tree) |t| {
            var snips: std.ArrayList(parse.Snippet) = .empty;
            try collectSnippets(a, t.file.nodes, &snips);
            for (snips.items) |sn| try out.append(a, .{ .label = sn.name.text(t.src), .kind = K.snippet, .detail = "snippet" });
        }
    }
}

/// `name : Type` of a script name, when its line above or itself says so.
fn annotation(src: []const u8, n: parse.Span) []const u8 {
    var ls = n.start;
    var line_end = std.mem.indexOfScalarPos(u8, src, ls, '\n') orelse src.len;
    var line = src[ls..line_end];
    // `f : T` may be the line itself; else look at the line above (`f =` after `f :`).
    if (std.mem.indexOf(u8, line, " : ") == null and ls > 1) {
        const pe = ls - 1;
        var ps = pe;
        while (ps > 0 and src[ps - 1] != '\n') ps -= 1;
        line = src[ps..pe];
        ls = @intCast(ps);
        line_end = pe;
        if (!std.mem.startsWith(u8, line, n.text(src))) return "";
    }
    if (std.mem.indexOf(u8, line, " : ") == null) return "";
    return std.mem.trimEnd(u8, line, " \r");
}

fn collectSnippets(a: Allocator, nodes: []const parse.Node, out: *std.ArrayList(parse.Snippet)) !void {
    for (nodes) |n| switch (n) {
        .snippet => |s| {
            try out.append(a, s);
            try collectSnippets(a, s.body, out);
        },
        .element => |e| try collectSnippets(a, e.kids, out),
        .if_ => |x| {
            for (x.arms) |arm| try collectSnippets(a, arm.body, out);
            if (x.else_) |e| try collectSnippets(a, e, out);
        },
        .each => |x| {
            try collectSnippets(a, x.body, out);
            if (x.else_) |e| try collectSnippets(a, e, out);
        },
        .key => |x| try collectSnippets(a, x.body, out),
        .await_ => |x| {
            try collectSnippets(a, x.pending, out);
            if (x.then_) |pt| try collectSnippets(a, pt.body, out);
            if (x.catch_) |pt| try collectSnippets(a, pt.body, out);
        },
        .match_ => |x| for (x.cases) |cs| try collectSnippets(a, cs.body, out),
        else => {},
    };
}

/// The innermost element or block open before `off`, read from the tags
/// (a stack of names; a void or self-closed element does not open).
fn innermostOpen(sc: *const schemam.Schema, src: []const u8, off: usize, what: enum { tag, block }) ?[]const u8 {
    var stack: [64][]const u8 = undefined;
    var n: usize = 0;
    var i: usize = 0;
    while (i < off and i < src.len) {
        if (std.mem.startsWith(u8, src[i..], "<script")) {
            i = (std.mem.indexOfPos(u8, src, i, "</script>") orelse return null) + 9;
            continue;
        }
        if (std.mem.startsWith(u8, src[i..], "<!--")) {
            i = (std.mem.indexOfPos(u8, src, i, "-->") orelse return null) + 3;
            continue;
        }
        const c = src[i];
        const opener: u8 = if (what == .tag) '<' else '{';
        if (c == opener and i + 1 < src.len) {
            const sig = src[i + 1];
            const closing = if (what == .tag) sig == '/' else sig == '/';
            const opening = if (what == .tag) std.ascii.isAlphabetic(sig) else sig == '#';
            if (closing or opening) {
                const ns = i + 1 + @as(usize, if (what == .tag and opening) 0 else 1);
                var q = ns;
                while (q < src.len and schemam.isTagChar(src[q])) q += 1;
                const name = src[ns..q];
                // A close counts once it is written out (`{/each}`), not the one typed at the point.
                if (closing and (q >= off or q >= src.len or src[q] != (if (what == .tag) @as(u8, '>') else '}'))) {
                    i = q;
                    continue;
                }
                if (closing) {
                    if (n > 0) n -= 1;
                } else if (what == .block or !selfClosed(sc, src, q, name)) {
                    if (n < stack.len) {
                        stack[n] = name;
                        n += 1;
                    }
                }
                i = q;
                continue;
            }
        }
        if (what == .tag and c == '{') {
            i = (balanced(src, i + 1, '}') orelse return null) + 1;
            continue;
        }
        i += 1;
    }
    return if (n > 0) stack[n - 1] else null;
}

fn selfClosed(sc: *const schemam.Schema, src: []const u8, from: usize, name: []const u8) bool {
    if (sc.isVoid(name)) return true;
    var i = from;
    while (i < src.len and src[i] != '>') {
        if (src[i] == '{') {
            i = (balanced(src, i + 1, '}') orelse return false) + 1;
            continue;
        }
        if (src[i] == '"') {
            i = (std.mem.indexOfScalarPos(u8, src, i + 1, '"') orelse return false) + 1;
            continue;
        }
        i += 1;
    }
    return i > 0 and i < src.len and src[i - 1] == '/';
}

// ---- go to definition ----

pub const Location = struct { path: []const u8, range: Range };

pub fn define(a: Allocator, io: Io, req: Request) Allocator.Error![]const Location {
    var an = try Analyzer.init(a, io, req);
    const src = req.text;
    const off = offsetOf(src, req.position);
    var out: std.ArrayList(Location) = .empty;
    var ws = off;
    while (ws > 0 and (isWord(src[ws - 1]))) ws -= 1;
    var we = off;
    while (we < src.len and isWord(src[we])) we += 1;
    const word = src[ws..we];
    // The name of a `{#snippet}` at a component use (JF7): the slot's render in the component.
    if (word.len > 0) if (treeAt(a, src, req.good, off)) |t| {
        for (try scopem.componentsUsed(a, t.src, t.file.nodes)) |use| for (use.el.kids) |k| {
            if (k != .snippet or t.off < k.snippet.name.start or t.off > k.snippet.name.end) continue;
            const sa = (try slotArg(&an, use.name, k.snippet.name.text(t.src), 0)) orelse return out.items;
            const c = scopem.callOf(sa.mod.src, sa.render.e) orelse return out.items;
            try out.append(a, locAt(sa.mod, sa.render.e.toks[0].start, c.name.len));
            return out.items;
        };
    };
    // The path of an import.
    for (try importsm.scanTemplate(a, src)) |im| {
        const at = offsetIn(src, im.path) orelse continue;
        if (off < at or off > at + im.path.len) continue;
        switch (try importsm.targetOf(a, importsm.dirOf(an.key), im)) {
            .key => |key| try an.start(&out, key),
            else => {},
        }
        return out.items;
    }
    switch (contextAt(req.schema, src, off)) {
        .tag_name => {
            var s = off;
            while (s > 0 and (isWord(src[s - 1]) or src[s - 1] == '.')) s -= 1;
            const name = src[s..we];
            if (name.len > 0 and std.ascii.isUpper(name[0])) if (an.keyOf(name)) |key| try an.start(&out, key);
        },
        .attr_name => |t| {
            if (t.tag.len == 0 or !std.ascii.isUpper(t.tag[0])) return out.items;
            const m = an.module(t.tag) orelse return out.items;
            // A prop, or the bindable prop of `bind:name` (its field of `Binds`, CB1).
            for ([_][]const parse.Field{ m.props, m.fields }) |fs| for (fs) |p| if (std.mem.eql(u8, p.name, word)) {
                if (offsetIn(m.src, p.name)) |o| try out.append(a, locAt(m, o, p.name.len));
            };
        },
        .script => {
            try definedInScript(&an, &out, word);
            // A field or a prop that a load line reads (`users`, `user_id`).
            if (out.items.len == 0) if (try defHead(a, src, we)) |d| if (d.rhs.len == 0 or isTemplateName(an.self, src[d.rhs[0].start..d.rhs[0].end])) {
                const self = an.self;
                for ([_][]const parse.Field{ self.fields, self.props }) |fs| for (fs) |f| if (std.mem.eql(u8, f.name, word)) {
                    if (offsetIn(self.src, f.name)) |o| try out.append(a, locAt(self, o, word.len));
                };
            };
        },
        .expr => |x| {
            if (word.len == 0) return out.items;
            if (std.ascii.isUpper(word[0])) {
                // `Plain` of `{@render Plain.view}`, `Counter.Model`: the module.
                if (an.module(word)) |m| try out.append(a, fileStart(m));
                if (out.items.len == 0) try definedInScript(&an, &out, word);
                return out.items;
            }
            const before = pathBefore(a, src, x.start, ws);
            if (before.path.len == 0) if (effectParam(src, contextAt(req.schema, src, off), word)) |p| {
                try out.append(a, locAt(an.self, p.at, word.len));
                return out.items;
            };
            const tree = treeAt(a, src, req.good, off);
            var scope = Scope.init(&an, tree, src, off);
            if (before.path.len > 0) {
                if (before.path[0].len == 0) return out.items;
                const t = scope.typeOfPath(before.path) orelse return out.items;
                const fs = an.fieldsOf(t) orelse return out.items;
                for (fs) |f| if (std.mem.eql(u8, f.field.name, word)) {
                    if (offsetIn(f.mod.src, f.field.name)) |o| try out.append(a, locAt(f.mod, o, word.len));
                };
                return out.items;
            }
            if (scope.find(word)) |b| {
                try out.append(a, locAt(an.self, scope.tree.back(b.at), word.len));
                return out.items;
            }
            if (x.owner == .block and std.mem.eql(u8, x.word, "render")) if (tree) |t| {
                var snips: std.ArrayList(parse.Snippet) = .empty;
                try collectSnippets(a, t.file.nodes, &snips);
                for (snips.items) |sn| if (std.mem.eql(u8, sn.name.text(t.src), word)) {
                    try out.append(a, locAt(an.self, t.back(sn.name.start), word.len));
                    return out.items;
                };
            };
            const self = an.self;
            for (self.fields) |f| if (std.mem.eql(u8, f.name, word)) {
                if (offsetIn(self.src, f.name)) |o| try out.append(a, locAt(self, o, word.len));
                return out.items;
            };
            for (self.props) |f| if (std.mem.eql(u8, f.name, word)) {
                if (offsetIn(self.src, f.name)) |o| try out.append(a, locAt(self, o, word.len));
                return out.items;
            };
            if (std.mem.eql(u8, word, "model")) {
                if (aliasNamed(self.aliases, self.model)) |al| if (offsetIn(self.src, al.name)) |o| try out.append(a, locAt(self, o, al.name.len));
                return out.items;
            }
            try definedInScript(&an, &out, word);
        },
        else => {},
    }
    return out.items;
}

/// A top-level name or type alias of the template's scripts.
fn definedInScript(an: *Analyzer, out: *std.ArrayList(Location), word: []const u8) !void {
    const self = an.self;
    if (word.len == 0) return;
    for (self.names) |n| if (std.mem.eql(u8, n.text(self.src), word)) {
        try out.append(an.a, locAt(self, n.start, word.len));
        return;
    };
    for (self.aliases) |al| if (std.mem.eql(u8, al.name, word) or (std.mem.startsWith(u8, al.name, word) and al.name.len > word.len and al.name[word.len] == '(')) {
        if (offsetIn(self.src, al.name)) |o| try out.append(an.a, locAt(self, o, word.len));
        return;
    };
}

fn locAt(m: anytype, off: u32, len: usize) Location {
    return .{ .path = m.path, .range = rangeOf(m.src, off, off + len) };
}

fn fileStart(m: *const Module) Location {
    return .{ .path = m.path, .range = rangeOf(m.src, 0, 0) };
}

/// The components that a tag can name with no new import: the other `.boink` files of the
/// template's directory, from the disk and the open buffers, and the imported components.
fn siblingNames(an: *Analyzer) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    const self_base = std.fs.path.stem(an.req.path);
    for (try filesIn(an, importsm.dirOf(an.key))) |name| {
        if (!std.mem.endsWith(u8, name, ".boink")) continue;
        const stem = std.fs.path.stem(name);
        if (std.mem.eql(u8, stem, self_base) or !std.ascii.isUpper(stem[0])) continue;
        try addName(an.a, &out, stem);
    }
    for (an.binds) |b| {
        const key = b.key orelse continue;
        for ([_][]const u8{ ".boink", ".js", ".ts" }) |ext| if (an.fileOf(key, ext) != null) try addName(an.a, &out, b.name);
    }
    sortm.texts(out.items);
    return out.items;
}

fn addName(a: Allocator, out: *std.ArrayList([]const u8), name: []const u8) Allocator.Error!void {
    for (out.items) |o| if (std.mem.eql(u8, o, name)) return;
    try out.append(a, name);
}

/// The names in the directory `dir` (from the root), from the disk and the open buffers. The name
/// of a directory ends in `/`.
fn filesIn(an: *Analyzer, dir: []const u8) Allocator.Error![]const []const u8 {
    var tree: importsm.Tree = .{ .a = an.a, .io = an.io, .root = an.root };
    var out: std.ArrayList([]const u8) = .empty;
    for (try tree.list(dir)) |name| try out.append(an.a, name);
    const path = try an.pathOf(dir);
    for (an.req.open) |d| if (std.mem.eql(u8, std.fs.path.dirname(d.path) orelse ".", path)) try addName(an.a, &out, std.fs.path.basename(d.path));
    return out.items;
}

/// In the path of an `import` line (`import /lib/`, `import ./`): the directories and the modules
/// of the directory that is typed. False elsewhere.
fn pathItems(an: *Analyzer, out: *std.ArrayList(Item), off: u32) Allocator.Error!bool {
    const a = an.a;
    const before = an.req.text[0..off];
    const line = std.mem.trimStart(u8, before[if (std.mem.lastIndexOfScalar(u8, before, '\n')) |n| n + 1 else 0..], " \t");
    if (!std.mem.startsWith(u8, line, "import ")) return false;
    const path = std.mem.trimStart(u8, line["import ".len..], " \t");
    const slash = std.mem.lastIndexOfScalar(u8, path, '/') orelse return false;
    if (std.mem.indexOfAny(u8, path, " \t\"") != null) return false;
    // A module of the typed directory, for its key.
    const typed = importsm.parse(try std.mem.concat(a, u8, &.{ "import ", path[0 .. slash + 1], "X" }), 0).?;
    const dir = switch (try importsm.targetOf(a, importsm.dirOf(an.key), typed)) {
        .key => |k| importsm.dirOf(k),
        else => return true,
    };
    next: for (try filesIn(an, dir)) |name| {
        if (std.mem.endsWith(u8, name, "/")) {
            const sub = name[0 .. name.len - 1];
            if (importsm.mayHoldModules(sub)) try out.append(a, .{ .label = sub, .kind = K.folder, .detail = "directory" });
            continue;
        }
        const ext = std.fs.path.extension(name);
        const stem = withoutExt(name);
        for (std.enums.values(importsm.Kind)) |kind| {
            if (!std.mem.eql(u8, ext, kind.ext()) or !std.ascii.isUpper(stem[0])) continue;
            if (std.mem.eql(u8, try importsm.inDir(a, dir, stem), an.key)) continue;
            // `X.boink` and `X.roc` are one module.
            for (out.items) |i| if (std.mem.eql(u8, i.label, stem)) continue :next;
            try out.append(a, .{ .label = stem, .kind = K.module, .detail = name });
        }
    }
    return true;
}

// ---- hover: the type P3 knows, and the read or write set (`boink explain`) ----

pub const Hover = struct {
    contents: struct { kind: []const u8 = "markdown", value: []const u8 },
    range: ?Range = null,
};

/// A row of `boink explain --json` (gen.zig `explainReport`).
const Explained = struct {
    line: u32,
    col: u32,
    kind: []const u8,
    what: []const u8,
    reads: ?[]const []const u8 = null,
    writes: ?[]const []const u8 = null,
    labels: ?[]const []const u8 = null,
    why: ?[]const u8 = null,
    /// The length of a leaf's or an arm's text (`write`, `arm` rows, R1, V2): the part ends there.
    len: ?u32 = null,
    /// A `function` row: what the function reads of each parameter (DS3).
    params: ?[]const FnParam = null,
    /// A row with no set (`snippet`, `render`, `recursive part`): its text.
    text: ?[]const u8 = null,
};

const FnParam = struct { name: []const u8, reads: ?[]const []const u8 = null, why: ?[]const u8 = null, changes: ?[]const []const u8 = null };

pub fn hover(a: Allocator, io: Io, req: Request) Allocator.Error!?Hover {
    var an = try Analyzer.init(a, io, req);
    const src = req.text;
    const off = offsetOf(src, req.position);
    var md: std.ArrayList(u8) = .empty;
    var range: ?Range = null;
    // The type of the name under the point, where P3 knows it.
    var ws = off;
    while (ws > 0 and isWord(src[ws - 1])) ws -= 1;
    var we = off;
    while (we < src.len and isWord(src[we])) we += 1;
    const word = src[ws..we];
    const ctx = contextAt(req.schema, src, off);
    const rf = if (an.route) |h| h.file else null;
    const rows = try explainRows(a, req, src, rf);
    // A site of a recursive part (SR7): the render of the next level, or the self-use.
    if (try siteHover(a, req, src, off, ws, we, ctx, rows)) |h| {
        try md.appendSlice(a, h);
        range = rangeOf(src, ws, we);
    }
    // A handler's parameter (`|t|`): the event text, or a subscription's type from the schema (A9).
    const param = if (ctx == .expr and ctx.expr.owner == .attr and std.mem.startsWith(u8, ctx.expr.word, "on")) paramAt(src, ctx.expr.start, we) else null;
    if (md.items.len == 0 and param != null and std.mem.eql(u8, word, param.?) and pathBefore(a, src, ctx.expr.start, ws).path.len == 0) {
        const ty = eventType(req.schema, ctx.expr.tag, ctx.expr.ty, ctx.expr.word);
        try md.print(a, "```roc\n{s} : {s}\n```\n{s}\n", .{ word, ty, try eventDetail(a, req.schema, ctx.expr.tag, ctx.expr.ty, ctx.expr.word) });
        range = rangeOf(src, ws, we);
    }
    // The handler's `Ctx` parameter (`|e, ctx|`, 4.5.1).
    if (md.items.len == 0 and ctx == .expr and ctx.expr.owner == .attr and std.mem.startsWith(u8, ctx.expr.word, "on")) if (ctxParamAt(src, ctx.expr.start, we)) |c| if (std.mem.eql(u8, word, c) and pathBefore(a, src, ctx.expr.start, ws).path.len == 0) {
        try md.print(a, "```roc\n{s} : Ctx({s})\n```\n{s}\n", .{ word, an.self.model, ctx_detail });
        range = rangeOf(src, ws, we);
    };
    // The parameters of `run` and `do` of a `<boink:effect>`: `io`, the writers, the `Cmd`.
    if (md.items.len == 0 and ctx == .expr and (ws == 0 or src[ws - 1] != '.')) if (effectParam(src, ctx, word)) |p| {
        var scope = Scope.init(&an, treeAt(a, src, req.good, off), src, off);
        try md.appendSlice(a, try effectParamHover(a, &scope, src, ctx.expr.start, word, p));
        range = rangeOf(src, ws, we);
    };
    // KE1: `e.key`, `e.mods.primary` of a typed event: the field's type and doc.
    if (md.items.len == 0 and param != null and ctx == .expr) if (typedEvent(req.schema, ctx.expr.tag, ctx.expr.ty, ctx.expr.word)) |te| {
        const before = pathBefore(a, src, ctx.expr.start, ws);
        if (before.path.len > 0 and std.mem.eql(u8, before.path[0], param.?)) if (typedFields(a, te, before.path[1..])) |fs| for (fs) |f| if (std.mem.eql(u8, f.name, word)) {
            const shown = try std.mem.join(a, ".", try std.mem.concat(a, []const u8, &.{ before.path, &.{word} }));
            try md.print(a, "```roc\n{s} : {s}\n```\n{s}\n", .{ shown, f.ty, f.doc });
            range = rangeOf(src, before.partial_start - (shown.len - word.len), we);
            break;
        };
    };
    // A load (LOAD_DESIGN 2.10): in the markup, as `user(m)` or in a load line.
    if (md.items.len == 0 and (ws == 0 or src[ws - 1] != '.')) if (loadNamed(an.self, word)) |l| {
        var scope = Scope.init(&an, if (ctx == .expr) treeAt(a, src, req.good, off) else null, src, off);
        const is_load = switch (ctx) {
            .expr => scope.find(word) == null,
            .script => ws == l.at or std.mem.startsWith(u8, src[we..], "(") or if (try defHead(a, src, we)) |d|
                loadNamed(an.self, d.name) != null and for (d.args) |x| {
                    if (std.mem.eql(u8, x, word)) break false;
                } else true
            else
                false,
            else => false,
        };
        if (is_load) {
            try md.appendSlice(a, try loadHover(&scope, l));
            range = rangeOf(src, ws, we);
        }
    };
    if (md.items.len == 0 and ctx == .expr and word.len > 0 and !std.ascii.isUpper(word[0])) {
        const x = ctx.expr;
        const before = pathBefore(a, src, x.start, ws);
        const tree = treeAt(a, src, req.good, off);
        var scope = Scope.init(&an, tree, src, off);
        if (before.path.len == 0 or before.path[0].len > 0) {
            const path = try std.mem.concat(a, []const u8, &.{ before.path, &.{word} });
            // A parameter alone has the hover of `paramHover`.
            const param_name = if (before.path.len == 0) if (scope.find(word)) |b| b.kind == .param else false else false;
            if (if (param_name) null else scope.typeOfPath(path)) |t| {
                const shown = try std.mem.join(a, ".", path);
                try md.print(a, "```roc\n{s} : {s}\n```\n", .{ shown, std.mem.trim(u8, t.text, " \t\r\n") });
                range = rangeOf(src, before.partial_start - (if (before.path.len > 0) shown.len - word.len else 0), we);
            } else if (before.path.len == 0) {
                if (scope.find(word)) |b| {
                    if (b.kind == .index) try md.print(a, "```roc\n{s} : U64\n```\nthe index of the item\n", .{word});
                    if (b.kind == .constant or b.kind == .key) try md.print(a, "```roc\n{s} = {s}\n```\n", .{ word, b.detail });
                    if (b.kind == .selected) try md.print(a, "```roc\n{s} : Bool\n```\nthis item's key is the selected one\n", .{word});
                    if (b.kind == .value) try md.print(a, "`{s}`: {s}, constant in its part\n", .{ word, b.detail });
                    if (b.kind == .pattern) try md.print(a, "`{s}`: {s}\n", .{ word, b.detail });
                    if (b.kind == .payload) try md.appendSlice(a, try payloadHover(a, &scope, word, b));
                    if (b.kind == .param) try md.appendSlice(a, try paramHover(a, io, &an, req, word, b));
                } else if (try snippetHover(a, tree, x, word, src[we..], rows)) |h| {
                    try md.appendSlice(a, h);
                } else if (try slotHover(a, &an, tree, x, word, src[we..])) |h| {
                    try md.appendSlice(a, h);
                } else for (an.self.names) |n| if (std.mem.eql(u8, n.text(an.self.src), word)) {
                    const ann = annotation(an.self.src, n);
                    if (ann.len > 0) try md.print(a, "```roc\n{s}\n```\n", .{ann});
                    break;
                };
                if (md.items.len > 0) range = rangeOf(src, ws, we);
            }
        }
    }
    // `lazy`, `lazy={{...}}` and `onrange={...}` in an `{#each}` header (WN2): the schema's doc of its lazy list.
    if (md.items.len == 0 and inEachHeader(src, ws)) {
        if (std.mem.eql(u8, word, "lazy") and !std.mem.startsWith(u8, src[we..], ".")) {
            if (req.schema.lazy) |lz| {
                try md.print(a, "**`lazy`** {s}\n\nThe host owns the window: it mounts the rows in view and the rows past each edge (`overscan`), and sizes the rest. `lazy={{{{ initial: 100, overscan: 8, stripe: 6 }}}}` sets the options (whole numbers): `initial` the rows mounted before the host knows the layout and on a host with no layout (default 50), `overscan` the rows past each edge (default 4), `stripe` the period of `:nth-child` colors that the host keeps true (default 2). With `onrange` the handler gets the rows in view.\n", .{lz.doc});
                if (lz.parents.len > 0) {
                    var names: std.ArrayList(u8) = .empty;
                    for (lz.parents, 0..) |t, k| try names.print(a, "{s}`<{s}>`", .{ if (k == 0) "" else ", ", t });
                    try md.print(a, "\nOn {s}: {s}{s}.\n", .{ req.schema.name, if (lz.only) "the only child of " else "in ", names.items });
                }
            } else try md.print(a, "**`lazy`**: the {s} schema has no lazy list yet\n", .{req.schema.name});
            range = rangeOf(src, ws, we);
        } else if (std.mem.eql(u8, word, "onrange") and std.mem.startsWith(u8, src[we..], "={")) {
            try md.appendSlice(a, "**`onrange=`** the handler of the rows in view of a lazy `{#each}`: `onrange={|r| shown = r}`.\n\n```roc\nr : Lazy.Shown\n```\n`{ start, end, len, pinned }`: places `start` to `end` (exclusive) of `len`, and the place of the row that holds the focus. The host calls it after the first layout and after a scroll, a resize or a list write that changes one of them, at most once for each frame. Only with `lazy`.\n");
            range = rangeOf(src, ws, we);
        }
    }
    // `delay=` and `key=` in an `{#await}` header (RT14, AW3).
    if (md.items.len == 0 and std.mem.startsWith(u8, src[we..], "={") and inHeader(src, ws, "{#await")) {
        if (std.mem.eql(u8, word, "delay")) {
            try md.appendSlice(a, await_delay_doc);
            range = rangeOf(src, ws, we);
        } else if (std.mem.eql(u8, word, "key")) {
            try md.appendSlice(a, await_key_doc);
            range = rangeOf(src, ws, we);
        }
    }
    // A static directive's name: its entry, its call, the kind and the modifiers (D3).
    if (ctx == .attr_name) if (try directiveHover(a, req.schema, src, ctx.attr_name.start, an.self.arg_names)) |h| {
        try md.appendSlice(a, h.md);
        range = rangeOf(src, ctx.attr_name.start, h.end);
    };
    if (md.items.len == 0 and (ctx == .script or ctx == .expr)) if (try knownHover(&an, ws, we)) |h| {
        try md.appendSlice(a, h.md);
        range = rangeOf(src, ws, h.end);
    };
    // The read or write set of the hole, handler, keys or label scope around the point.
    // The names `run` and `do` of a `<boink:effect>` show the rows of their braces: the key.
    const effect_name = ctx == .attr_name and std.mem.eql(u8, ctx.attr_name.tag, "boink:effect") and (std.mem.eql(u8, word, "run") or std.mem.eql(u8, word, "do")) and std.mem.startsWith(u8, src[we..], "={");
    if (try explainAt(a, src, if (effect_name) we + 2 else off, rows)) |text| {
        if (md.items.len > 0) try md.appendSlice(a, "\n---\n\n");
        try md.appendSlice(a, text);
    }
    if (md.items.len == 0) return null;
    return .{ .contents = .{ .value = md.items }, .range = range };
}

/// Where the component `comp` renders its slot `slot`, and the argument `k` it gives.
const SlotArg = struct { mod: *Module, render: parse.Render, arg: ?parse.Span };

fn slotArg(an: *Analyzer, comp: []const u8, slot: []const u8, k: u32) Allocator.Error!?SlotArg {
    const m = an.module(comp) orelse return null;
    if (!m.boink) return null;
    const file = parseTree(an.a, m.src) orelse return null;
    var rf: scopem.RenderFind = .{ .name = slot };
    try scopem.slotRender(an.a, m.src, file.nodes, &rf);
    const r = rf.found orelse return null;
    return .{ .mod = m, .render = r, .arg = scopem.callArg(r.e, k) };
}

/// A snippet parameter. In the content of a slot (JF7) it is an argument that the
/// component gives: the argument's source, and its type when the argument is a path whose
/// type the hover in the component knows.
fn paramHover(a: Allocator, io: Io, an: *Analyzer, req: Request, word: []const u8, b: scopem.Binding) Allocator.Error![]const u8 {
    if (b.comp.len == 0) {
        // P3a (TS5): the declared type, or "inferred at each use".
        if (b.ty.len > 0) return std.fmt.allocPrint(a, "```roc\n{s} : {s}\n```\nparameter {d} of `{{#snippet {s}}}`\n", .{ word, b.ty, b.arg + 1, b.snippet });
        return std.fmt.allocPrint(a, "`{s}`: parameter {d} of `{{#snippet {s}}}`, inferred at each use\n", .{ word, b.arg + 1, b.snippet });
    }
    var o: std.ArrayList(u8) = .empty;
    const sa = try slotArg(an, b.comp, b.snippet, b.arg);
    const arg = if (sa) |s| if (s.arg) |sp| sp.text(s.mod.src) else null else null;
    if (arg) |text| {
        const path = for (text) |c| {
            if (!isWord(c) and c != '.') break false;
        } else text.len > 0 and !std.ascii.isUpper(text[0]);
        if (path) {
            var sub = req;
            sub.path = sa.?.mod.path;
            sub.text = sa.?.mod.src;
            sub.good = null;
            sub.position = positionOf(sub.text, sa.?.arg.?.end - 1);
            if (try hover(a, io, sub)) |h| {
                const v = h.contents.value;
                const head = "```roc\n";
                if (std.mem.startsWith(u8, v, head)) if (std.mem.indexOf(u8, v, "\n```")) |end| if (std.mem.indexOf(u8, v[0..end], " : ")) |colon|
                    try o.print(a, "```roc\n{s} : {s}\n```\n", .{ word, v[colon + 3 .. end] });
            }
        }
    }
    try o.print(a, "argument {d} of the slot `{s}` of `{s}`", .{ b.arg + 1, b.snippet, b.comp });
    if (arg) |text| try o.print(a, ": `{s}` of `{s}` in {s}.boink", .{ text, std.mem.trim(u8, sa.?.render.e.span.text(sa.?.mod.src), " \t\r\n"), b.comp });
    try o.append(a, '\n');
    return o.items;
}

/// The name of a slot in its render (`{@render row(it)}` in a component, not a snippet of
/// the template): how a use gives its content.
/// The name of a snippet of the template in its `{@render name(` (P3a, TS5): the snippet with
/// its parameter types.
fn snippetHover(a: Allocator, tree: ?Tree, x: anytype, word: []const u8, after: []const u8, rows: []const Explained) Allocator.Error!?[]const u8 {
    if (x.owner != .block or !std.mem.eql(u8, x.word, "render") or !std.mem.startsWith(u8, after, "(")) return null;
    const t = tree orelse return null;
    var snips: std.ArrayList(parse.Snippet) = .empty;
    try collectSnippets(a, t.file.nodes, &snips);
    for (snips.items) |sn| if (std.mem.eql(u8, sn.name.text(t.src), word)) {
        var o: std.ArrayList(u8) = .empty;
        try o.print(a, "```roc\n{s}(", .{word});
        for (sn.params, 0..) |pm, k| {
            if (k > 0) try o.appendSlice(a, ", ");
            try o.appendSlice(a, pm.text(t.src));
            if (k < sn.types.len) if (sn.types[k]) |ts| try o.print(a, " : {s}", .{ts.text(t.src)});
        }
        const recursive = for (rows) |r| {
            if (std.mem.eql(u8, r.kind, "recursive part") and offsetOf(t.src, .{ .line = r.line - 1, .character = 0 }) + (r.col - 1) == sn.open) break true;
        } else false;
        try o.print(a, ")\n```\na snippet of this template, {s}\n", .{if (recursive) "a recursive part" else "expanded in place"});
        return o.items;
    };
    return null;
}

fn slotHover(a: Allocator, an: *Analyzer, tree: ?Tree, x: anytype, word: []const u8, after: []const u8) Allocator.Error!?[]const u8 {
    if (!an.self.component or x.owner != .block or !std.mem.eql(u8, x.word, "render") or !std.mem.startsWith(u8, after, "(")) return null;
    const t = tree orelse return null;
    var snips: std.ArrayList([]const u8) = .empty;
    try scopem.snippetNames(a, t.src, t.file.nodes, &snips);
    for (snips.items) |sn| if (std.mem.eql(u8, sn, word)) return null;
    var rf: scopem.RenderFind = .{ .name = word };
    try scopem.slotRender(a, t.src, t.file.nodes, &rf);
    const r = rf.found orelse return null;
    const n = (scopem.callOf(t.src, r.e) orelse return null).args;
    const how = if (std.mem.eql(u8, word, scopem.default_slot) and n == 0) "the content between the tags of a use" else try std.fmt.allocPrint(a, "a `{{#snippet {s}(...)}}` at a use, with {d} parameter(s)", .{ word, n });
    return try std.fmt.allocPrint(a, "`{s}`: a slot of this component: {s}\n", .{ word, how });
}

/// A `{:case}` payload: its type when it is a whole argument of the top-level tag and the
/// union of the `{#match}` value is known; else its pattern.
fn payloadHover(a: Allocator, scope: *Scope, word: []const u8, b: scopem.Binding) Allocator.Error![]const u8 {
    const k = for (scope.at.names, 0..) |n, i| {
        if (n.at == b.at) break i;
    } else scope.at.names.len;
    if (b.match) |m| if (b.tag.len > 0) if (leadingPath(a, m.e.span.text(scope.tree.src))) |path|
        if (scope.typeOfPathIn(path, k)) |t| if (scope.an.walk().tagArg(t, b.tag, b.arg)) |ty|
            return std.fmt.allocPrint(a, "```roc\n{s} : {s}\n```\nargument {d} of `{s}`, in `{{:case {s}}}`\n", .{ word, ty.text, b.arg + 1, b.tag, b.detail });
    return std.fmt.allocPrint(a, "`{s}`: a payload of `{{:case {s}}}`\n", .{ word, b.detail });
}

/// `off` is in the inner braces of the last `lazy={{ ... }}` between `start` and `off` (WN2).
fn inLazyOptions(src: []const u8, start: u32, off: u32) bool {
    const seg = src[start..off];
    const i = std.mem.lastIndexOf(u8, seg, "lazy={") orelse return false;
    var depth: i32 = 0;
    for (seg[i + 5 ..]) |c| switch (c) {
        '{' => depth += 1,
        '}' => depth -= 1,
        else => {},
    };
    return depth == 2;
}

/// `pos` is in the header of an `{#each}`, at the depth of its own braces: the last `{#`
/// before it opens `{#each`, and every brace after that is closed.
fn inEachHeader(src: []const u8, pos: u32) bool {
    return inHeader(src, pos, "{#each");
}

/// `pos` is in the header of the block that `start` opens (`{#each`, `{#await`), outside braces.
fn inHeader(src: []const u8, pos: u32, start: []const u8) bool {
    const open = std.mem.lastIndexOf(u8, src[0..pos], "{#") orelse return false;
    if (!std.mem.startsWith(u8, src[open..], start)) return false;
    var depth: i32 = 0;
    for (src[open..pos]) |c| switch (c) {
        '{' => depth += 1,
        '}' => depth -= 1,
        else => {},
    };
    return depth == 1;
}

/// The hover of `delay=` in an `{#await}` header (RT14).
const await_delay_doc = "**`delay=`** the milliseconds (`U64`, a literal or a model expression read at each start) of the pending part's delay: `{#await task delay={150}}`.\n\nIn the first `ms` after a start the await shows what it showed before: nothing on its first mount, the previous part on a restart. A settle in that time shows its part at once. Else the pending part shows at `ms` and stays at least `ms`, so a fast load does not flash it. A server render, and the hydration of its page, show the pending part at once. L3: `View.await_delayed`.\n";
/// The hover of `key=` in an `{#await}` header (AW3).
const await_key_doc = "**`key=`** the key of the task: a new key cancels the running task and starts it again. Without `key=`, the key is the model names and item paths the task reads.\n";

/// The hover of the `static` directive whose name starts at `start` (`in:css|global`): the
/// entry's doc, the Roc code boink writes, the kind's and the modifiers' docs.
fn directiveHover(a: Allocator, sc: *const schemam.Schema, src: []const u8, start: u32, names: gen.ArgNames) Allocator.Error!?struct { md: []const u8, end: u32 } {
    var e: u32 = start;
    while (e < src.len and !std.ascii.isWhitespace(src[e]) and src[e] != '=' and src[e] != '>' and !std.mem.startsWith(u8, src[e..], "/>")) e += 1;
    const name = src[start..e];
    const colon = std.mem.indexOfScalar(u8, name, ':') orelse return null;
    const d = sc.directive(name[0..colon]) orelse return null;
    if (d.form != .static) return null;
    var it = std.mem.splitScalar(u8, name[colon + 1 ..], '|');
    const arg = it.first();
    // The arg as gen lowers it: a `<script>` name, an import, qualified, else the pattern (E5).
    const parts = gen.resolveArg(d, arg, names);
    var md: std.ArrayList(u8) = .empty;
    try md.print(a, "**`{s}:`** {s}\n\n```roc\n{s}({s}{s}{s}(", .{ d.prefix, d.doc, d.call, parts.pre, if (arg.len > 0) arg else "kind", parts.post });
    try md.appendSlice(a, if (e < src.len and src[e] == '=') "options" else "{}");
    try md.append(a, ')');
    var mods: std.ArrayList(u8) = .empty;
    while (it.next()) |m| if (d.mod(m)) |x| {
        if (x.method.len > 0) try md.print(a, ".{s}()", .{x.method});
        try mods.print(a, "`|{s}`: {s}\n\n", .{ x.name, x.doc });
    } else try mods.print(a, "`|{s}`: not a modifier of `{s}:`\n\n", .{ m, d.prefix });
    try md.appendSlice(a, ")\n```\n\n");
    if (std.mem.eql(u8, parts.from, d.module) or std.mem.eql(u8, parts.from, "schema")) {
        for (sc.argsOf(d)) |x| if (std.mem.eql(u8, x.name, arg)) try md.print(a, "`{s}`: {s}\n\n", .{ x.name, x.doc });
    } else if (arg.len > 0) try md.print(a, "`{s}`: from {s}, a function of an options record\n\n", .{ arg, parts.from });
    try md.appendSlice(a, mods.items);
    try md.appendSlice(a, "a static attribute: its value reads no name of the template");
    return .{ .md = md.items, .end = e };
}

/// The rows of `boink explain` of the template; empty when boink rejects it (its diagnostic
/// says why). `rf`: the file is a route file (RT3), compiled with its names.
fn explainRows(a: Allocator, req: Request, src: []const u8, rf: ?routesm.File) Allocator.Error![]const Explained {
    const base = std.fs.path.basename(req.path);
    const module = if (rf) |f| f.module else if (std.mem.endsWith(u8, base, ".boink")) base[0 .. base.len - ".boink".len] else base;
    var d: diagm.Diag = .{ .gpa = a, .file = base, .src = src };
    const out = gen.compile(a, src, .{ .file = base, .module = module, .explain = .json, .schema = req.schema, .route = if (rf) |f| f.route else null }, &d) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Reported => return &.{},
    };
    return std.json.parseFromSliceLeaky([]const Explained, a, out.explain, .{ .ignore_unknown_fields = true }) catch &.{};
}

/// SR7: on a site of a recursive part (the render of a snippet of it in a snippet of it, or the
/// component that uses itself), what it renders. The `recursive part` rows of `boink explain`
/// are at the snippets of the part, or at the self-use.
fn siteHover(a: Allocator, req: Request, src: []const u8, off: u32, ws: u32, we: u32, ctx: Context, rows: []const Explained) Allocator.Error!?[]const u8 {
    const word = src[ws..we];
    if (word.len == 0) return null;
    var target: ?Explained = null;
    if (ctx == .tag_name) {
        const base = std.fs.path.basename(req.path);
        if (ws == 0 or src[ws - 1] != '<' or !std.mem.eql(u8, word, std.fs.path.stem(base))) return null;
        for (rows) |r| {
            if (!std.mem.eql(u8, r.kind, "recursive part")) continue;
            const at = offsetOf(src, .{ .line = r.line - 1, .character = 0 }) + (r.col - 1);
            if (at < src.len and src[at] == '<') target = r;
        }
    } else if (ctx == .expr and ctx.expr.owner == .block and std.mem.eql(u8, ctx.expr.word, "render") and std.mem.startsWith(u8, src[we..], "(")) {
        const open: u32 = @intCast(std.mem.lastIndexOf(u8, src[0..off], "{@render") orelse return null);
        const file = parseTree(a, src) orelse return null;
        var snips: std.ArrayList(parse.Snippet) = .empty;
        try collectSnippets(a, file.nodes, &snips);
        var inside = false;
        var to: ?Explained = null;
        for (snips.items) |sn| for (rows) |r| {
            if (!std.mem.eql(u8, r.kind, "recursive part") or offsetOf(src, .{ .line = r.line - 1, .character = 0 }) + (r.col - 1) != sn.open) continue;
            if (std.mem.eql(u8, sn.name.text(src), word)) to = r;
            if (try holdsRender(a, sn.body, open)) inside = true;
        };
        if (inside) target = to;
    }
    const r = target orelse return null;
    const text = r.text orelse return null;
    const cap = std.mem.indexOf(u8, text, "cap ") orelse return null;
    const end = std.mem.indexOfScalarPos(u8, text, cap, ',') orelse text.len;
    return try std.fmt.allocPrint(a, "renders the next level of `{s}` (recursive part, {s})\n", .{ word, text[cap..end] });
}

/// Is the `{@render}` at `open` in `nodes`, outside a nested `{#snippet}`?
fn holdsRender(a: Allocator, nodes: []const parse.Node, open: u32) Allocator.Error!bool {
    for (nodes) |n| if (switch (n) {
        .render => |r| r.open == open or (if (r.fallback) |f| try holdsRender(a, f, open) else false),
        .element => |e| try holdsRender(a, e.kids, open),
        .if_ => |x| found: {
            for (x.arms) |arm| if (try holdsRender(a, arm.body, open)) break :found true;
            break :found if (x.else_) |e| try holdsRender(a, e, open) else false;
        },
        .each => |x| try holdsRender(a, x.body, open) or (if (x.else_) |e| try holdsRender(a, e, open) else false),
        .key => |x| try holdsRender(a, x.body, open),
        .await_ => |x| try holdsRender(a, x.pending, open) or (if (x.then_) |pt| try holdsRender(a, pt.body, open) else false) or (if (x.catch_) |pt| try holdsRender(a, pt.body, open) else false),
        .match_ => |x| found: {
            for (x.cases) |cs| if (try holdsRender(a, cs.body, open)) break :found true;
            break :found false;
        },
        else => false,
    }) return true;
    return false;
}

/// The `boink explain` rows of the innermost part around `off`, as Markdown.
fn explainAt(a: Allocator, src: []const u8, off: u32, rows: []const Explained) Allocator.Error!?[]const u8 {
    // DS3: on the name of a script function (in `<script>` or `<script public>`), its `function`
    // row: what it reads of each parameter.
    for (rows) |r| {
        if (!std.mem.eql(u8, r.kind, "function")) continue;
        const start = offsetOf(src, .{ .line = r.line - 1, .character = 0 }) + (r.col - 1);
        if (off < start or off > start + (r.len orelse 0)) continue;
        var line: std.ArrayList(u8) = .empty;
        try line.print(a, "**function** `{s}`", .{r.what});
        if (r.params) |ps| {
            for (ps, 0..) |p, k| {
                try line.print(a, "{s} `{s}` reads ", .{ if (k == 0) ":" else ";", p.name });
                if (p.reads) |paths| {
                    if (paths.len == 0) try line.appendSlice(a, "nothing of it");
                    for (paths, 0..) |q, i| try line.print(a, "{s}`{s}`", .{ if (i == 0) "" else ", ", q });
                } else try line.print(a, "all ({s})", .{p.why orelse "no reason"});
                // WI3: what its result changes of the parameter, when a write followed it.
                if (p.changes) |paths| for (paths, 0..) |q, i| try line.print(a, "{s}`{s}`", .{ if (i == 0) " and changes " else ", ", q });
            }
        } else try line.print(a, ": not followed ({s})", .{r.why orelse "no reason"});
        try line.appendSlice(a, "\n\n_boink explain_");
        return line.items;
    }
    // The innermost part: the latest start before the point whose text holds it.
    var best: ?u32 = null;
    for (rows) |r| {
        // A static directive has no part to show: its name has its own hover.
        // A `function` row is in the script.
        if (std.mem.eql(u8, r.kind, "static") or std.mem.eql(u8, r.kind, "function")) continue;
        const start = offsetOf(src, .{ .line = r.line - 1, .character = 0 }) + (r.col - 1);
        if (start > off) continue;
        const end = if (r.len) |n| start + n else partEnd(src, start) orelse continue;
        if (off > end) continue;
        if (best == null or start > best.?) best = start;
    }
    const at = best orelse return null;
    // In a leaf or an arm of a handler body (R1, V2): its handler's row too.
    var handler_at: ?u32 = null;
    for (rows) |r| {
        if (!std.mem.eql(u8, r.kind, "handler")) continue;
        const start = offsetOf(src, .{ .line = r.line - 1, .character = 0 }) + (r.col - 1);
        if (start > off or start == at) continue;
        const end = partEnd(src, start) orelse continue;
        if (off > end) continue;
        if (handler_at == null or start > handler_at.?) handler_at = start;
    }
    var leaf = false;
    for (rows) |r| {
        const start = offsetOf(src, .{ .line = r.line - 1, .character = 0 }) + (r.col - 1);
        if (start == at and (std.mem.eql(u8, r.kind, "write") or std.mem.eql(u8, r.kind, "arm"))) leaf = true;
    }
    // On a handler: the sets of its arms too (V2, docs/BOINK_RUN_WRITES.md 3.2), which the
    // engine joins at run time from the arms that ran.
    var arms_to: ?u32 = null;
    for (rows) |r| {
        const start = offsetOf(src, .{ .line = r.line - 1, .character = 0 }) + (r.col - 1);
        if (start == at and !leaf and std.mem.eql(u8, r.kind, "handler")) arms_to = partEnd(src, start);
    }
    var md: std.ArrayList(u8) = .empty;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    for (rows) |r| {
        const start = offsetOf(src, .{ .line = r.line - 1, .character = 0 }) + (r.col - 1);
        const of_handler = leaf and handler_at != null and start == handler_at.? and std.mem.eql(u8, r.kind, "handler");
        const its_arm = arms_to != null and start > at and start <= arms_to.? and std.mem.eql(u8, r.kind, "arm");
        if ((start != at and !of_handler and !its_arm) or std.mem.eql(u8, r.kind, "static")) continue;
        const set = r.reads orelse r.writes orelse r.labels;
        const verb = if (r.writes != null or std.mem.eql(u8, r.kind, "handler")) "writes" else if (std.mem.eql(u8, r.kind, "scope")) "reads and writes" else "reads";
        var line: std.ArrayList(u8) = .empty;
        // PV11: the value form is a `View({})` built from data, built again when its reads change.
        if (std.mem.eql(u8, r.kind, "view")) try line.appendSlice(a, "a view value (`View({})`), built again when its reads change\n\n");
        const name = if (std.mem.eql(u8, r.kind, "keys")) "keys of" else if (std.mem.eql(u8, r.kind, "scope")) "label scope of" else r.kind;
        if (r.text) |t| {
            // A `snippet`, `render` or `recursive part` row has a text and no set.
            try line.print(a, "**{s}** `{s}`: {s}\n\n", .{ r.kind, r.what, t });
            if (!(try seen.getOrPut(a, line.items)).found_existing) try md.appendSlice(a, line.items);
            continue;
        }
        if (std.mem.eql(u8, r.kind, "arm"))
            try line.print(a, "**arm {s}** {s} ", .{ r.what, verb })
        else if (r.what.len == 0)
            try line.print(a, "**{s}** {s} ", .{ name, verb })
        else
            try line.print(a, "**{s}** `{s}` {s} ", .{ name, r.what, verb });
        if (set) |paths| {
            if (paths.len == 0) try line.appendSlice(a, "nothing of the model");
            for (paths, 0..) |p, k| try line.print(a, "{s}`{s}`", .{ if (k == 0) "" else ", ", p });
        } else try line.print(a, "all of the model ({s})", .{r.why orelse "no labels"});
        try line.appendSlice(a, "\n\n");
        if ((try seen.getOrPut(a, line.items)).found_existing) continue;
        try md.appendSlice(a, line.items);
    }
    try md.appendSlice(a, "_boink explain_");
    return md.items;
}

/// The end of the part whose row starts at `start`: a `{...}` tag or hole, a `<tag ...>`,
/// or an expression up to its hole's `}`.
fn partEnd(src: []const u8, start: u32) ?u32 {
    if (start >= src.len) return null;
    if (src[start] == '{') return @intCast(balanced(src, start + 1, '}') orelse return null);
    if (src[start] == '<') {
        var i: usize = start + 1;
        while (i < src.len and src[i] != '>') {
            if (src[i] == '{') {
                i = (balanced(src, i + 1, '}') orelse return null) + 1;
            } else if (src[i] == '"') {
                i = (std.mem.indexOfScalarPos(u8, src, i + 1, '"') orelse return null) + 1;
            } else i += 1;
        }
        return @intCast(@min(i, src.len));
    }
    return @intCast(balanced(src, start, '}') orelse return null);
}

// ---- one request, answered as JSON (the worker's output, or in-process) ----

/// The answer to `req` as the JSON of its result: diagnostics, completion
/// items or locations, with positions of the protocol.
pub fn answer(a: Allocator, io: Io, request: Request) Allocator.Error![]const u8 {
    // NV1b: the target of the template, from the platform line of its app (as `boink emit`):
    // a Blitz app has no `<boink:port>`, and a DVUI or macOS app has its closed vocabulary.
    var req = request;
    req.schema = schemam.forFile(a, io, request.path) catch &schemam.html;
    var w: Io.Writer.Allocating = .init(a);
    const opts: std.json.Stringify.Options = .{ .emit_null_optional_fields = false };
    const json = &w.writer;
    if (std.mem.eql(u8, req.op, "diagnose")) {
        std.json.Stringify.value(try diagnoseUses(a, io, req), opts, json) catch return error.OutOfMemory;
    } else if (std.mem.eql(u8, req.op, "complete")) {
        std.json.Stringify.value(try complete(a, io, req), opts, json) catch return error.OutOfMemory;
    } else if (std.mem.eql(u8, req.op, "define")) {
        std.json.Stringify.value(try define(a, io, req), opts, json) catch return error.OutOfMemory;
    } else if (std.mem.eql(u8, req.op, "hover")) {
        std.json.Stringify.value(try hover(a, io, req), opts, json) catch return error.OutOfMemory;
    } else {
        json.writeAll("null") catch return error.OutOfMemory;
    }
    return w.written();
}

// ---- tests ----

const testing = std.testing;

const sample =
    \\<script lang="roc">
    \\Todo : { id : Str, title : Str, done : Bool }
    \\
    \\Model : { todos : List(Todo), draft : Str }
    \\
    \\left : List(Todo) -> U64
    \\left = |ts| ts.len()
    \\</script>
    \\
    \\<ul>
    \\  {#each todos as todo (todo.id)}
    \\    <li onclick={|ev2, c| todo.done = !todo.done}>{todo.title} {left(todos)}</li>
    \\  {/each}
    \\</ul>
    \\
;

fn pointAfter(src: []const u8, needle: []const u8) Position {
    const k = std.mem.indexOf(u8, src, needle).? + needle.len;
    return positionOf(src, k);
}

fn hasLabel(items: []const Item, label: []const u8) bool {
    for (items) |it| if (std.mem.eql(u8, it.label, label)) return true;
    return false;
}

test "PU6: completion and hover of the known names; NEAR NAME as a diagnostic (SCRIPT_MODULE_DESIGN 3)" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const app =
        \\<script lang="roc">
        \\Model : { n : U64 }
        \\
        \\in
        \\</script>
        \\<script public lang="roc">
        \\
        \\</script>
        \\<p>{n}</p>
    ;
    var req: Request = .{ .op = "complete", .path = "/nowhere/App.boink", .text = app, .position = pointAfter(app, "\nin") };
    var items = try complete(a, testing.io, req);
    try testing.expect(hasLabel(items, "init!"));
    try testing.expect(!hasLabel(items, "Model"));
    try testing.expect(!hasLabel(items, "init"));
    // In `<script public>` no types; a component has no known values.
    const comp = "<script lang=\"roc\" component>\n\n</script>\n<p></p>";
    req.text = comp;
    req.position = pointAfter(comp, "component>\n");
    items = try complete(a, testing.io, req);
    try testing.expect(hasLabel(items, "Props") and hasLabel(items, "Binds") and !hasLabel(items, "init!"));
    const public = "<script public lang=\"roc\">\n\n</script>\n<p></p>";
    req.text = public;
    req.position = pointAfter(public, "\"roc\">\n");
    items = try complete(a, testing.io, req);
    try testing.expect(hasLabel(items, "init!") and !hasLabel(items, "Model"));
    // Not inside a line.
    const mid = "<script lang=\"roc\">\nx = in\n</script>\n<p></p>";
    req.text = mid;
    req.position = pointAfter(mid, "x = in");
    try testing.expectEqual(@as(usize, 0), (try complete(a, testing.io, req)).len);

    const defs = "<script lang=\"roc\">\nModel : { n : U64 }\n\ninit! = |_, _| { n: 1 }\n\nintit = 2\n</script>\n<p>{n}</p>";
    req = .{ .op = "hover", .path = "/nowhere/App.boink", .text = defs, .position = pointAfter(defs, "\nini") };
    const h = (try hover(a, testing.io, req)).?;
    try testing.expect(std.mem.indexOf(u8, h.contents.value, "`init!` is public: boink knows the name (app template).") != null);
    req.position = pointAfter(defs, "\nMod");
    try testing.expect(std.mem.indexOf(u8, (try hover(a, testing.io, req)).?.contents.value, "`Model` is a type that boink reads") != null);
    const d = diagnose(a, "App.boink", "<script lang=\"roc\">\nModel : { n : U64 }\n\nintit! = 2\n</script>\n<p>{n}</p>") catch unreachable;
    try testing.expectEqualStrings("NEAR NAME", d.diagnostics[0].code);
    try testing.expectEqual(@as(u8, 2), d.diagnostics[0].severity);
}

test "an indented script: completion, hover, definition and diagnostics at the places of the source" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const app =
        \\<script lang="roc">
        \\  import core.Loaded
        \\  Model : {
        \\    n : U64,
        \\    users : Loaded(U64, Str, Str),
        \\  }
        \\
        \\  get! = |_id, _io| Ok("a")
        \\  user = users.at(n).from(get!)
        \\  in
        \\</script>
        \\<p>{n}</p>
    ;
    var req: Request = .{ .op = "complete", .path = "/nowhere/App.boink", .text = app, .position = .{ .line = 9, .character = 4 } };
    try testing.expect(hasLabel(try complete(a, testing.io, req), "init!"));
    req.position = pointAfter(app, "users.at(");
    try testing.expect(hasLabel(try complete(a, testing.io, req), "n"));
    req.op = "define";
    req.position = pointAfter(app, "<p>{");
    const field = try define(a, testing.io, req);
    try testing.expectEqual(Position{ .line = 3, .character = 4 }, field[0].range.start);
    req.position = pointAfter(app, "from(ge");
    const func = try define(a, testing.io, req);
    try testing.expectEqual(Position{ .line = 7, .character = 2 }, func[0].range.start);
    req.op = "hover";
    req.position = pointAfter(app, "  Mod");
    try testing.expect(std.mem.indexOf(u8, (try hover(a, testing.io, req)).?.contents.value, "`Model` is a type that boink reads") != null);
    // A script with no code yet, and a line that goes on with a definition.
    const empty = "<script lang=\"roc\" component>\n\t\n</script>\n<p></p>";
    req = .{ .op = "complete", .path = "/nowhere/App.boink", .text = empty, .position = pointAfter(empty, "component>\n\t") };
    try testing.expect(hasLabel(try complete(a, testing.io, req), "Binds"));
    const inner = "<script lang=\"roc\">\n\tx =\n\t\tin\n</script>\n<p></p>";
    req.text = inner;
    req.position = pointAfter(inner, "\tin");
    try testing.expectEqual(@as(usize, 0), (try complete(a, testing.io, req)).len);
    const near_name = "<script lang=\"roc\">\n\tModel : { n : U64 }\n\n\tintit! = 2\n</script>\n<p>{n}</p>";
    const d = try diagnose(a, "App.boink", near_name);
    try testing.expectEqualStrings("NEAR NAME", d.diagnostics[0].code);
    try testing.expectEqual(Position{ .line = 3, .character = 1 }, d.diagnostics[0].range.start);
    const mixed = try diagnose(a, "App.boink", "<script lang=\"roc\">\n\tModel : { n : U64 }\n  x = 2\n</script>\n<p>{n}</p>");
    try testing.expectEqualStrings("INDENTATION", mixed.diagnostics[0].code);
    try testing.expectEqual(Position{ .line = 2, .character = 2 }, mixed.diagnostics[0].range.start);
}

test "LD7: completion in a load line, hover as `Loaded.Load(..)`, definition of a load" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\<script lang="roc">
        \\import core.Loaded
        \\import core.Http
        \\
        \\User : { id : U64, name : Str }
        \\Model : {
        \\    user_id : U64,
        \\    users : Loaded(U64, User, Http.Error),
        \\}
        \\
        \\get_user! = |_id, _io| Err(Canceled)
        \\
        \\user = users.at(user_id).from(get_user!)
        \\member = |id| users.at(id).from(get_user!)
        \\friend = users.at(user.ready()?.id).from(get_user!)
        \\
        \\title = |m| user(m).loading()
        \\other = |user| user
        \\</script>
        \\<p>{user.loading()} {member(1).loading()}</p>
        \\{@load user}
    ;
    var req: Request = .{ .op = "complete", .path = "/nowhere/App.boink", .text = src };
    const at = struct {
        fn f(al: Allocator, r: *Request, base: []const u8, line: []const u8) ![]const Item {
            const k = std.mem.indexOf(u8, base, "title =").?;
            r.text = try std.mem.concat(al, u8, &.{ base[0..k], line, "\n", base[k..] });
            r.position = positionOf(r.text, k + line.len);
            return complete(al, testing.io, r.*);
        }
    }.f;
    // The caches at the start of the right side: fields of a `Loaded` type only.
    var items = try at(a, &req, src, "x = u");
    try testing.expect(hasLabel(items, "users") and !hasLabel(items, "user_id"));
    items = try at(a, &req, src, "x = users.");
    try testing.expect(hasLabel(items, "at") and items.len == 1);
    items = try at(a, &req, src, "x = users.at(user_id).");
    try testing.expect(hasLabel(items, "from") and items.len == 1);
    // The key: fields, loads and arguments; a load has its functions after a dot.
    items = try at(a, &req, src, "x = |n| users.at(");
    try testing.expect(hasLabel(items, "user_id") and hasLabel(items, "user") and hasLabel(items, "n") and !hasLabel(items, "get_user!"));
    items = try at(a, &req, src, "x = users.at(user.");
    try testing.expect(hasLabel(items, "ready") and !hasLabel(items, "user_id"));
    // The body: the script's names and arguments, no field and no load (LOAD BODY).
    items = try at(a, &req, src, "x = users.at(1).from(");
    try testing.expect(hasLabel(items, "get_user!") and !hasLabel(items, "user_id") and !hasLabel(items, "user"));
    // A function is no load line.
    items = try at(a, &req, src, "x = |m| m.");
    try testing.expectEqual(@as(usize, 0), items.len);
    // A load in a hole.
    req.text = src;
    req.position = pointAfter(src, "<p>{");
    items = try complete(a, testing.io, req);
    for (items) |it| if (std.mem.eql(u8, it.label, "user")) try testing.expectEqualStrings("Loaded.Load(U64, User, Http.Error), a load", it.detail);
    try testing.expect(hasLabel(items, "user"));

    req.op = "hover";
    const hov = struct {
        fn f(al: Allocator, r: *Request, needle: []const u8, back: u32) ![]const u8 {
            var p = pointAfter(r.text, needle);
            p.character -= back;
            r.position = p;
            const h = (try hover(al, testing.io, r.*)) orelse return "";
            return h.contents.value;
        }
    }.f;
    const ty = "user : Loaded.Load(U64, User, Http.Error)\n";
    for ([_][2][]const u8{ .{ "<p>{us", "" }, .{ "|m| us", "" }, .{ "\nus", "" }, .{ "friend = users.at(us", "" }, .{ "{@load us", "" } }) |c|
        try testing.expect(std.mem.indexOf(u8, try hov(a, &req, c[0], 0), ty) != null);
    try testing.expect(std.mem.indexOf(u8, try hov(a, &req, "{user.loading()} {mem", 0), "member(id) : Loaded.Load(U64, User, Http.Error)") != null);
    // A parameter named as a load is no load.
    try testing.expect(std.mem.indexOf(u8, try hov(a, &req, "other = |user| us", 0), "Loaded.Load") == null);

    req.op = "define";
    const def_line = positionOf(src, std.mem.indexOf(u8, src, "\nuser =").? + 1).line;
    for ([_][]const u8{ "<p>{us", "|m| us", "friend = users.at(us", "{@load us" }) |needle| {
        req.position = pointAfter(src, needle);
        const locs = try define(a, testing.io, req);
        try testing.expectEqual(@as(usize, 1), locs.len);
        try testing.expectEqual(def_line, locs[0].range.start.line);
    }
    // A field that a load line reads.
    req.position = pointAfter(src, "users.at(user_");
    const locs = try define(a, testing.io, req);
    try testing.expectEqual(@as(usize, 1), locs.len);
    try testing.expectEqual(positionOf(src, std.mem.indexOf(u8, src, "user_id : U64").?).line, locs[0].range.start.line);
}

test "lsp_analyze: positions count UTF-16 units and round-trip" {
    const src = "ab\nc\u{e9}\u{1f600}{x}\n";
    try testing.expectEqual(Position{ .line = 1, .character = 4 }, positionOf(src, 10));
    for ([_]u32{ 0, 2, 3, 4, 10, 13 }) |o| try testing.expectEqual(o, offsetOf(src, positionOf(src, o)));
    try testing.expectEqual(@as(u32, 2), offsetOf(src, .{ .line = 0, .character = 9 }));
}

test "lsp_analyze: a broken nest rule of the platform's schema is the NESTING diagnostic at the tag" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const sc = comptime blk: {
        var s = schemam.html;
        s.nest = &.{.{ .tag = "menu-item", .parents = &.{"menu"}, .doc = "An item is in a menu." }};
        break :blk s;
    };
    const src = "<script lang=\"roc\">\nModel : { n : U64 }\n</script>\n<div><menu-item>{n.to_str()}</menu-item></div>\n";
    const r = try diagnoseUses(arena.allocator(), testing.io, .{ .op = "diagnose", .path = "/x/Nest.boink", .text = src, .schema = &sc });
    try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
    try testing.expectEqualStrings("NESTING", r.diagnostics[0].code);
    try testing.expectEqual(Position{ .line = 3, .character = 6 }, r.diagnostics[0].range.start);
    try testing.expectEqual(Position{ .line = 3, .character = 10 }, r.diagnostics[0].range.end);
}

test "lsp_analyze: diagnostics are boink's messages, with a range" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const bad = "<script lang=\"roc\">\nModel : { n : U64 }\n</script>\n\n<ul>\n\t<li>{n}\n</ul>\n";
    const r = try diagnose(a, "/x/Bad.boink", bad);
    try testing.expect(!r.parsed);
    try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
    try testing.expectEqualStrings("TAG MISMATCH", r.diagnostics[0].code);
    try testing.expectEqual(Position{ .line = 6, .character = 0 }, r.diagnostics[0].range.start);
    try testing.expectEqual(Position{ .line = 6, .character = 4 }, r.diagnostics[0].range.end);
    const good = try diagnose(a, "/x/Sample.boink", sample);
    try testing.expect(good.parsed);
    try testing.expectEqual(@as(usize, 0), good.diagnostics.len);
    const named = try diagnose(a, "/x/sample.boink", sample);
    try testing.expectEqualStrings("FILE NAME", named.diagnostics[0].code);
}

test "lsp_analyze: the context of a point, from the text alone" {
    const src = "<script lang=\"roc\">x = 1</script>\n<p class:a={b.c} title=\"t {d}\">{e.f</p>";
    try testing.expect(contextAt(&schemam.html, src, std.mem.indexOf(u8, src, "x = 1").?) == .script);
    const in_attr = contextAt(&schemam.html, src, std.mem.indexOf(u8, src, "b.c").? + 2);
    try testing.expectEqualStrings("class:a", in_attr.expr.word);
    try testing.expectEqual(Owner.attr, in_attr.expr.owner);
    try testing.expect(contextAt(&schemam.html, src, std.mem.indexOf(u8, src, "{d}").? + 1).expr.owner == .attr);
    // An unclosed hole: the rest of the text is in it.
    try testing.expect(contextAt(&schemam.html, src, src.len).expr.owner == .hole);
    try testing.expect(contextAt(&schemam.html, src, std.mem.indexOf(u8, src, "<p").? + 2) == .tag_name);
    try testing.expect(contextAt(&schemam.html, "{#ea", 4) == .block_word);
    // Raw content (the schema's `raw_content`): no hole in `<style>`, a hole after it.
    const css = "<div><style>a { color: red }</style>{x}</div>";
    try testing.expect(contextAt(&schemam.html, css, std.mem.indexOf(u8, css, "color").?) == .none);
    try testing.expect(contextAt(&schemam.html, css, std.mem.indexOf(u8, css, "x}").? + 1) == .expr);
    // `_` in a tag (T6, DVUI `text_input`): the whole name, in both scanners.
    const dv = "<column><menu_item><text_input value={v} ";
    try testing.expectEqualStrings("text_input", contextAt(&schemam.dvui, dv, dv.len).attr_name.tag);
    try testing.expectEqualStrings("text_input", contextAt(&schemam.dvui, dv, std.mem.indexOf(u8, dv, "{v}").? + 1).expr.tag);
    try testing.expectEqualStrings("menu_item", innermostOpen(&schemam.dvui, dv, std.mem.indexOf(u8, dv, "<text_input").?, .tag).?);
}

test "lsp_analyze: completion of fields, names in scope, and while typing" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const fields = try complete(a, testing.io, .{ .op = "complete", .path = "/x/Sample.boink", .text = sample, .position = pointAfter(sample, "{todo.") });
    try testing.expect(hasLabel(fields, "title") and hasLabel(fields, "done") and !hasLabel(fields, "draft"));
    const names = try complete(a, testing.io, .{ .op = "complete", .path = "/x/Sample.boink", .text = sample, .position = pointAfter(sample, "onclick={|ev2, c| ") });
    for ([_][]const u8{ "todo", "todos", "draft", "model", "ev2", "c", "left", "drop" }) |n| try testing.expect(hasLabel(names, n));
    // The `Ctx` is the handler's parameter (4.5.1): no implicit `ctx`.
    try testing.expect(!hasLabel(names, "ctx"));
    // The parameter's name, not `event` (boink 0.15.0); in the bars, not yet.
    try testing.expect(!hasLabel(names, "event"));
    const in_bars = try complete(a, testing.io, .{ .op = "complete", .path = "/x/Sample.boink", .text = sample, .position = pointAfter(sample, "onclick={|ev") });
    try testing.expect(!hasLabel(in_bars, "ev2"));
    // `{todo.` typed in a new hole: the buffer does not parse; the item is still in scope.
    const k = std.mem.indexOf(u8, sample, "{left").?;
    const typed = try std.mem.concat(a, u8, &.{ sample[0..k], "{todo.", sample[k..] });
    const live = try complete(a, testing.io, .{ .op = "complete", .path = "/x/Sample.boink", .text = typed, .good = sample, .position = positionOf(typed, k + 6) });
    try testing.expect(hasLabel(live, "title"));
}

test "lsp_analyze: a type of `<script public>` gives its fields, as a private one (PU2, SCRIPT_MODULE_DESIGN 4.3)" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const k = std.mem.indexOf(u8, sample, "Todo : {").?;
    const e = std.mem.indexOfScalarPos(u8, sample, k, '\n').? + 1;
    const pub_text = try std.mem.concat(a, u8, &.{ sample[0..k], sample[e..], "<script public lang=\"roc\">\n", sample[k..e], "</script>\n" });
    const fields = try complete(a, testing.io, .{ .op = "complete", .path = "/x/Sample.boink", .text = pub_text, .position = pointAfter(pub_text, "{todo.") });
    try testing.expect(hasLabel(fields, "title") and hasLabel(fields, "done"));
}

test "lsp_analyze: completion of `<boink:media>`, its attributes and its features (the html schema)" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nModel : { scheme : Str }\n</script>\n<main>\n\t<boink:media feature=\"prefers-\" on={|e| scheme = e} />\n\t<p>{scheme}</p>\n</main>\n";
    const tags = try complete(a, testing.io, .{ .op = "complete", .path = "/x/M.boink", .text = src, .position = pointAfter(src, "<boink:m") });
    try testing.expect(hasLabel(tags, "boink:media"));
    const attrs = try complete(a, testing.io, .{ .op = "complete", .path = "/x/M.boink", .text = src, .position = pointAfter(src, "<boink:media ") });
    try testing.expect(hasLabel(attrs, "feature") and hasLabel(attrs, "on") and !hasLabel(attrs, "name"));
    const values = try complete(a, testing.io, .{ .op = "complete", .path = "/x/M.boink", .text = src, .position = pointAfter(src, "feature=\"prefers-") });
    // Every feature of the schema, in its order, whatever is typed: the client filters.
    const features = schemam.html.sub("media").?.words;
    try testing.expectEqual(features.len, values.len);
    for (features, values) |f, it| try testing.expectEqualStrings(f.name, it.label);
    try testing.expect(hasLabel(values, "prefers-color-scheme"));
    // Another attribute's value gets nothing.
    const other = try complete(a, testing.io, .{ .op = "complete", .path = "/x/M.boink", .text = "<boink:port name=\"p\" />", .position = pointAfter("<boink:port name=\"p\" />", "name=\"") });
    try testing.expectEqual(@as(usize, 0), other.len);
}

test "lsp_analyze: `<boink:frame>` (A9): the tag, its one attribute, the type of the handler's parameter" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nimport core.Motion\nModel : { bar : Motion }\n</script>\n<main>\n\t{#if bar.moving()}<boink:frame on={|t| bar = bar.step(t)} />{/if}\n\t<boink:media feature=\"prefers-color-scheme\" on={|t| bar = bar.to(1)} />\n\t<p onclick={|_| bar = bar.to(0)}>{bar.value()}</p>\n</main>\n";
    const tags = try complete(a, testing.io, .{ .op = "complete", .path = "/x/F.boink", .text = src, .position = pointAfter(src, "<boink:f") });
    try testing.expect(hasLabel(tags, "boink:frame"));
    for (tags) |it| if (std.mem.eql(u8, it.label, "boink:frame")) try testing.expectEqualStrings(schemam.html.sub("frame").?.doc, it.detail);
    const attrs = try complete(a, testing.io, .{ .op = "complete", .path = "/x/F.boink", .text = src, .position = pointAfter(src, "<boink:frame ") });
    try testing.expectEqual(@as(usize, 1), attrs.len);
    try testing.expectEqualStrings("on", attrs[0].label);
    // `t` in its handler is the time, an F64; in another subscription's or an element's, the text.
    const detail = struct {
        fn of(items: []const Item) []const u8 {
            for (items) |it| if (std.mem.eql(u8, it.label, "t")) return it.detail;
            return "none";
        }
    }.of;
    const in_frame = try complete(a, testing.io, .{ .op = "complete", .path = "/x/F.boink", .text = src, .position = pointAfter(src, "bar.step(") });
    try testing.expect(std.mem.startsWith(u8, detail(in_frame), "F64, the event of <boink:frame>"));
    const in_media = try complete(a, testing.io, .{ .op = "complete", .path = "/x/F.boink", .text = src, .position = pointAfter(src, "on={|t| bar = bar.to(") });
    try testing.expectEqualStrings("Str, the event data", detail(in_media));
    const h = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/F.boink", .text = src, .position = pointAfter(src, "bar.step(") })).?;
    try testing.expect(std.mem.indexOf(u8, h.contents.value, "t : F64") != null);
    // An element's handler of an untyped event: its parameter is the event text (EV1: a
    // click is an `Input.PointerEvent`).
    const el = "<p oninput={|ev2| n = ev2}>x</p>";
    const hp = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/E.boink", .text = el, .position = pointAfter(el, "n = ev") })).?;
    try testing.expect(std.mem.indexOf(u8, hp.contents.value, "ev2 : Str") != null);
    // Its `Ctx` parameter (4.5.1), any name.
    const wc = "<script lang=\"roc\">\nModel : { n : Str }\n</script>\n<p onclick={|ev2, cx| cx.log!(ev2)}>x</p>";
    const hc = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/E.boink", .text = wc, .position = pointAfter(wc, "| c") })).?;
    try testing.expect(std.mem.indexOf(u8, hc.contents.value, "cx : Ctx(Model)") != null);
    // An element's handler with `|_|` binds no name.
    const in_el = try complete(a, testing.io, .{ .op = "complete", .path = "/x/F.boink", .text = src, .position = pointAfter(src, "bar.to(0") });
    try testing.expectEqualStrings("none", detail(in_el));
}

test "lsp_analyze: the parameter of a typed event of a custom element (CE2) has the type of its use" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nModel : { on : Bool, s : Str }\n</script>\n<main><x-a onx-change|checked|stop={|v| on = v} onx-key|stop={|w| s = w}></x-a></main>";
    const typed = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/C.boink", .text = src, .position = pointAfter(src, "on = v") })).?;
    try testing.expect(std.mem.indexOf(u8, typed.contents.value, "v : _\n```\n`checked` of <x-a>, with the type of its use") != null);
    const text = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/C.boink", .text = src, .position = pointAfter(src, "s = w") })).?;
    try testing.expect(std.mem.indexOf(u8, text.contents.value, "w : Str") != null);
}

test "lsp_analyze: web-apis forms: a window path read has the type of its use; status and onsize are typed" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nModel : { on : Bool, s : Str, w : F64 }\n</script>\n<main><boink:window event=\"message\" on|data.text={|t| s = t} /><boink:window event=\"keydown\" on={|k| s = k} /><boink:status of=\"online\" on={|o| on = o} /><div onsize={|z| w = z.width}></div></main>";
    const path = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/W.boink", .text = src, .position = pointAfter(src, "s = t") })).?;
    try testing.expect(std.mem.indexOf(u8, path.contents.value, "t : _\n```\n`data.text` of <boink:window>, with the type of its use") != null);
    const key = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/W.boink", .text = src, .position = pointAfter(src, "s = k") })).?;
    try testing.expect(std.mem.indexOf(u8, key.contents.value, "k : Str") != null);
    const status = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/W.boink", .text = src, .position = pointAfter(src, "on = o") })).?;
    try testing.expect(std.mem.indexOf(u8, status.contents.value, "o : Bool") != null);
    const size = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/W.boink", .text = src, .position = pointAfter(src, "w = z") })).?;
    try testing.expect(std.mem.indexOf(u8, size.contents.value, "z : Input.Size") != null);
}

test "lsp_analyze: `<boink:listen>`: the tag, its five attributes, what each handler gets" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nimport Maps\nModel : { zoom : F64, why : Str }\n</script>\n<main><boink:listen to={Maps.moves} on={|v| zoom = v} onfail={|err| why = Str.inspect(err)} /></main>";
    const tags = try complete(a, testing.io, .{ .op = "complete", .path = "/x/L.boink", .text = src, .position = pointAfter(src, "<boink:l") });
    try testing.expect(hasLabel(tags, "boink:listen"));
    const attrs = try complete(a, testing.io, .{ .op = "complete", .path = "/x/L.boink", .text = src, .position = pointAfter(src, "<boink:listen ") });
    try testing.expectEqual(@as(usize, 5), attrs.len);
    for ([_][]const u8{ "to", "args", "on", "onfail", "onend" }) |w| try testing.expect(hasLabel(attrs, w));
    const v = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/L.boink", .text = src, .position = pointAfter(src, "zoom = v") })).?;
    try testing.expect(std.mem.indexOf(u8, v.contents.value, "v : _\n```\non={|v| ...}: runs for each value of the stream") != null);
    const err = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/L.boink", .text = src, .position = pointAfter(src, "Str.inspect(e") })).?;
    try testing.expect(std.mem.indexOf(u8, err.contents.value, "onfail={|err| ...}: runs once when the stream fails") != null);
}

test "lsp_analyze: a key handler's parameter is an Html.KeyEvent (KE1); its fields come from the schema" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nModel : { n : I64 }\n</script>\n<input onkeydown|shape={|e| if e.key == \"s\" and e.mods.primary { n = 1 }} onkeyup={|u| if u.repeat { n = 2 }} />";
    const h = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/K.boink", .text = src, .position = pointAfter(src, "| if e") })).?;
    try testing.expect(std.mem.indexOf(u8, h.contents.value, "e : Html.KeyEvent") != null);
    const hu = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/K.boink", .text = src, .position = pointAfter(src, "if u") })).?;
    try testing.expect(std.mem.indexOf(u8, hu.contents.value, "u : Html.KeyEvent") != null);
    const hk = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/K.boink", .text = src, .position = pointAfter(src, "e.ke") })).?;
    try testing.expect(std.mem.indexOf(u8, hk.contents.value, "e.key : Str") != null);
    const hm = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/K.boink", .text = src, .position = pointAfter(src, "e.mods.prim") })).?;
    try testing.expect(std.mem.indexOf(u8, hm.contents.value, "e.mods.primary : Bool") != null);
    const fields = try complete(a, testing.io, .{ .op = "complete", .path = "/x/K.boink", .text = src, .position = pointAfter(src, "if e.") });
    for ([_][]const u8{ "key", "code", "mods", "repeat" }) |l| try testing.expect(hasLabel(fields, l));
    const mods = try complete(a, testing.io, .{ .op = "complete", .path = "/x/K.boink", .text = src, .position = pointAfter(src, "e.mods.") });
    for ([_][]const u8{ "primary", "shift", "alt", "secondary" }) |l| try testing.expect(hasLabel(mods, l));
    try testing.expect(!hasLabel(mods, "key"));
    const names = try complete(a, testing.io, .{ .op = "complete", .path = "/x/K.boink", .text = src, .position = pointAfter(src, "if e.key == \"s\" and ") });
    for (names) |it| if (std.mem.eql(u8, it.label, "e")) try testing.expect(std.mem.startsWith(u8, it.detail, "Html.KeyEvent, the key event"));
    try testing.expect(hasLabel(names, "e"));
    // FM10: a checkbox's `onchange` is a `Bool`, wherever `type` stands among the attributes;
    // a text input's stays the event text.
    const cb = "<script lang=\"roc\">\nModel : { on : Bool, s : Str }\n</script>\n<input onchange={|c| on = c} type=\"checkbox\" /><input type=\"text\" onchange={|t| s = t} />";
    const hc = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/C.boink", .text = cb, .position = pointAfter(cb, "| on = c") })).?;
    try testing.expect(std.mem.indexOf(u8, hc.contents.value, "c : Bool") != null and std.mem.indexOf(u8, hc.contents.value, "the control is checked") != null);
    const ht = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/C.boink", .text = cb, .position = pointAfter(cb, "| s = t") })).?;
    try testing.expect(std.mem.indexOf(u8, ht.contents.value, "t : Str") != null);
    const cbn = try complete(a, testing.io, .{ .op = "complete", .path = "/x/C.boink", .text = cb, .position = pointAfter(cb, "on = ") });
    for (cbn) |it| if (std.mem.eql(u8, it.label, "c")) try testing.expect(std.mem.startsWith(u8, it.detail, "Bool, "));
}

test "lsp_analyze: the tag, attribute and event lists come from the schema (D2)" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nModel : { n : I64 }\n</script>\n<main>\n\t<p >x</p>\n\t<boink:beep on={|_| n = n + 1} />\n\t<b\n</main>\n";
    // The html schema: its own directives, then the core ones (D3), then the events.
    const attrs = try complete(a, testing.io, .{ .op = "complete", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "<p ") });
    const want = [_][]const u8{ "bind:value", "bind:checked", "bind:group", "class:", "style:", "transition:", "in:", "out:", "onclick", "oninput", "onchange", "onkeydown", "onkeyup", "onblur", "onfocus", "onsubmit", "ondblclick" };
    // These, in this order; the schema can add binds, directives and events between them.
    var found: usize = 0;
    for (attrs) |it| if (found < want.len and std.mem.eql(u8, want[found], it.label)) {
        found += 1;
    };
    try testing.expectEqual(want.len, found);
    // All that the schema has, and nothing more: a bound name once, no `refuse` entry, and no
    // directive of a keyed each's item root (`animate:`).
    var offered: std.StringHashMapUnmanaged(void) = .empty;
    for (schemam.html.bind) |b| if (b.refuse.len == 0) try offered.put(a, try std.fmt.allocPrint(a, "bind:{s}", .{b.name}), {});
    for (schemam.html.directives) |d| if (d.form != .bind and d.place != .each_item_root) try offered.put(a, try std.fmt.allocPrint(a, "{s}:", .{d.prefix}), {});
    for (schemam.html.events) |e| try offered.put(a, try std.fmt.allocPrint(a, "on{s}", .{e}), {});
    try testing.expectEqual(offered.count(), attrs.len);
    var names = offered.keyIterator();
    while (names.next()) |name| try testing.expect(hasLabel(attrs, name.*));
    const tags = try complete(a, testing.io, .{ .op = "complete", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "\t<b") });
    // By label, in the schema's order; the list can grow (A9: `boink:frame`).
    const want_tags = [_][]const u8{ "boink:port", "boink:every", "boink:window", "boink:effect", "boink:media", "boink:frame" };
    var k: usize = 0;
    var n: usize = 0;
    for (tags) |it| if (std.mem.startsWith(u8, it.label, "boink:")) {
        n += 1;
        if (k < want_tags.len and std.mem.eql(u8, want_tags[k], it.label)) k += 1;
    };
    try testing.expectEqual(want_tags.len, k);
    // Each subscription, and `boink:head`, which is none.
    try testing.expectEqual(schemam.html.subs.len + 1, n);
    try testing.expect(hasLabel(tags, "boink:head"));
    // Another schema gives other lists: nothing is fixed in the language server.
    const other: schemam.Schema = comptime schemam.resolve(.{
        .name = "test",
        .events = &.{"tap"},
        // `bind:value` twice (any element, and `slider`, section 16): one completion item. A
        // `refuse` entry: no item for `two:group`.
        .bind = &.{ .{ .name = "value", .hole = 12, .event = "input" }, .{ .name = "value", .tag = "slider", .hole = 12, .event = "change" }, .{ .name = "group", .refuse = "no" } },
        .directives = &.{ .{ .prefix = "two", .form = .bind }, .{ .prefix = "fx", .form = .hole, .hole = 14, .doc = "fx:x={e}" } },
        .subs = &.{.{ .kind = "beep", .order = 1, .arg = "tone", .doc = "a beep" }},
    });
    const o_attrs = try complete(a, testing.io, .{ .op = "complete", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "<p "), .schema = &other });
    try testing.expectEqual(@as(usize, 3), o_attrs.len);
    try testing.expectEqualStrings("two:value", o_attrs[0].label);
    try testing.expectEqualStrings("fx:", o_attrs[1].label);
    try testing.expectEqualStrings("ontap", o_attrs[2].label);
    const o_tags = try complete(a, testing.io, .{ .op = "complete", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "\t<b"), .schema = &other });
    try testing.expect(hasLabel(o_tags, "boink:beep") and !hasLabel(o_tags, "boink:port"));
    const o_args = try complete(a, testing.io, .{ .op = "complete", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "<boink:beep "), .schema = &other });
    try testing.expectEqual(@as(usize, 2), o_args.len);
    try testing.expectEqualStrings("tone", o_args[0].label);
}

test "lsp_analyze: static directives (D3): kinds and modifiers to complete, the hover, from the schema" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nModel : { open : Bool }\n</script>\n<main>{#if open}<p in:css|global out:c>x</p>{/if}</main>\n";
    const kinds = try complete(a, testing.io, .{ .op = "complete", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "out:c") });
    // The kinds of the `anim` arg set; the set can grow, so no exact count.
    try testing.expect(hasLabel(kinds, "out:css") and !hasLabel(kinds, "out:nope"));
    for (kinds) |it| try testing.expect(std.mem.startsWith(u8, it.label, "out:"));
    const mods = try complete(a, testing.io, .{ .op = "complete", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "in:css|") });
    // The modifiers of the `in` entry of the schema, in its order; the set can grow (D4b: `always`).
    try testing.expectEqual(schemam.html.directive("in").?.mods.len, mods.len);
    try testing.expectEqualStrings("in:css|local", mods[0].label);
    for ([_][]const u8{ "in:css|local", "in:css|global", "in:css|always" }) |l| try testing.expect(hasLabel(mods, l));
    const attrs = try complete(a, testing.io, .{ .op = "complete", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "<p ") });
    try testing.expect(hasLabel(attrs, "in:") and hasLabel(attrs, "transition:") and !hasLabel(attrs, "animate:"));
    const h = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "<p in:c") })).?;
    for ([_][]const u8{ "**`in:`** the intro", "Anim.intro(Anim.css({}).global())", "`css`: Anim.css", "`|global`: play also" }) |w| {
        if (std.mem.indexOf(u8, h.contents.value, w) == null) {
            std.debug.print("hover lacks {s}: {s}\n", .{ w, h.contents.value });
            return error.TestUnexpectedResult;
        }
    }
    // Another schema: other prefixes, kinds and methods; nothing is fixed in the server.
    const other: schemam.Schema = comptime schemam.resolve(.{
        .name = "test",
        .directives = &.{.{ .prefix = "fx", .form = .static, .call = "Fx.on", .arg = "Fx.{arg}", .arg_set = "fx", .mods = &.{.{ .name = "slow", .method = "slower", .doc = "slower" }}, .doc = "an effect" }},
        .arg_sets = &.{.{ .name = "fx", .args = &.{ .{ .name = "wobble", .doc = "it wobbles" }, .{ .name = "spin" } } }},
    });
    const osrc = "<main><p fx:wobble|slow fx:>x</p></main>\n";
    const ok = try complete(a, testing.io, .{ .op = "complete", .path = "/x/S.boink", .text = osrc, .position = pointAfter(osrc, " fx:"), .schema = &other });
    try testing.expectEqual(@as(usize, 2), ok.len);
    try testing.expectEqualStrings("fx:wobble", ok[0].label);
    const oh = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/S.boink", .text = osrc, .position = pointAfter(osrc, "<p fx:w"), .schema = &other })).?;
    try testing.expect(std.mem.indexOf(u8, oh.contents.value, "Fx.on(Fx.wobble({}).slower())") != null);
    try testing.expect(std.mem.indexOf(u8, oh.contents.value, "it wobbles") != null);
}

test "lsp_analyze: static directives (E5): the <script> functions of the engine type after in:; the hover lowers them" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nimport html.Anim\nimport Spin exposing [twirl]\nModel : { open : Bool }\n\nspin : {} -> Anim\nspin = |{}| Anim.fade({})\n\nfade : {} -> Anim\nfade = |{}| Anim.fly({ y: 4 })\n\nbump : U64 -> U64\nbump = |n| n + 1\n</script>\n<main>{#if open}<p in:spin out:twirl transition:x>x</p>{/if}</main>\n";
    const kinds = try complete(a, testing.io, .{ .op = "complete", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "transition:") });
    // The arg set in its order, then `spin`; `fade` once (the script's, shadowing); no `bump`.
    var labels: std.ArrayList([]const u8) = .empty;
    for (kinds) |it| try labels.append(a, it.label);
    const want = [_][]const u8{ "transition:css", "transition:fade", "transition:fly", "transition:slide", "transition:scale", "transition:blur", "transition:custom", "transition:spin" };
    try testing.expectEqual(want.len, labels.items.len);
    for (want, labels.items) |w, g| try testing.expectEqualStrings(w, g);
    try testing.expectEqualStrings("fade : {} -> Anim (<script>)", kinds[1].detail);
    try testing.expectEqualStrings("spin : {} -> Anim (<script>)", kinds[7].detail);
    const h = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "<p in:sp") })).?;
    for ([_][]const u8{ "Anim.intro(spin({}))", "`spin`: from <script>" }) |w| if (std.mem.indexOf(u8, h.contents.value, w) == null) {
        std.debug.print("hover lacks {s}: {s}\n", .{ w, h.contents.value });
        return error.TestUnexpectedResult;
    };
    const h2 = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "out:tw") })).?;
    try testing.expect(std.mem.indexOf(u8, h2.contents.value, "Anim.outro(twirl({}))") != null and std.mem.indexOf(u8, h2.contents.value, "from import Spin") != null);
}

test "lsp_analyze: static directives (E8): on the dvui target, the Tween kinds and the <script> functions of type Tween after in:" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nimport dvui.Tween\nModel : { open : Bool }\n\nspin : {} -> Tween\nspin = |{}| Tween.fade({})\n\nold : {} -> Anim\nold = |{}| Anim.fade({})\n</script>\n<window>{#if open}<label in:>x</label>{/if}</window>\n";
    const kinds = try complete(a, testing.io, .{ .op = "complete", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "<label in:"), .schema = &schemam.dvui });
    var labels: std.ArrayList([]const u8) = .empty;
    for (kinds) |it| try labels.append(a, it.label);
    // The `anim` set of packages/dvui/boink.zon, then `spin`; no `old` (of type `Anim`).
    const want = [_][]const u8{ "in:fade", "in:fly", "in:slide", "in:custom", "in:spin" };
    try testing.expectEqual(want.len, labels.items.len);
    for (want, labels.items) |w, g| try testing.expectEqualStrings(w, g);
    try testing.expectEqualStrings("spin : {} -> Tween (<script>)", kinds[4].detail);
    const h = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "<label in"), .schema = &schemam.dvui })).?;
    try testing.expect(std.mem.indexOf(u8, h.contents.value, "**`in:`** the intro") != null);
}

test "lsp_analyze: the mobile animation words (AN4): the kinds after in:, the attribute pose, the refusal on html" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nModel : { open : Bool }\n</script>\n<column >{#if open}<text in:>x</text>{/if}</column>\n";
    const kinds = try complete(a, testing.io, .{ .op = "complete", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "<text in:"), .schema = &schemam.android });
    for ([_][]const u8{ "in:fade", "in:fly", "in:scale", "in:custom", "in:per_os" }) |l| try testing.expect(hasLabel(kinds, l));
    try testing.expect(!hasLabel(kinds, "in:slide"));
    const attrs = try complete(a, testing.io, .{ .op = "complete", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "<column "), .schema = &schemam.ios });
    try testing.expect(hasLabel(attrs, "pose") and hasLabel(attrs, "spacing"));
    // The other targets have no `pose`: boink's refusal is the diagnostic.
    const bad = "<script lang=\"roc\">\nModel : { open : Bool }\n</script>\n<main><p pose={{ dy: 10 }}>x</p></main>\n";
    const r = try diagnose(a, "/x/P.boink", bad);
    try testing.expectEqualStrings("REFUSED ATTRIBUTE", r.diagnostics[0].code);
}

test "lsp_analyze: play: (K1) is refused on html with its own text, and is not offered in completion" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const bad = "<script lang=\"roc\">\nModel : { open : Bool }\n</script>\n<main><p play:fade>x</p></main>\n";
    const r = try diagnose(a, "/x/P.boink", bad);
    try testing.expectEqualStrings("REFUSED DIRECTIVE", r.diagnostics[0].code);
    try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "CSS") != null);
    const src = "<script lang=\"roc\">\nModel : { open : Bool }\n</script>\n<main><p >x</p></main>\n";
    const items = try complete(a, testing.io, .{ .op = "complete", .path = "/x/S.boink", .text = src, .position = pointAfter(src, "<p ") });
    try testing.expect(hasLabel(items, "in:") and !hasLabel(items, "play:"));
}

test "lsp_analyze: animate: (D5) only in the start tag of a keyed each item's root; its kind and modifier" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nModel : { xs : List(Str) }\n</script>\n<main>\n\t<p >x</p>\n\t{#each xs as x (x)}\n\t\t<li ><b >{x}</b></li>\n\t{/each}\n\t{#each xs as x}\n\t\t<dt >{x}</dt>\n\t{/each}\n\t{#each xs as x (x)}\n\t\t<dd animate:flip| >{x}</dd>\n\t{/each}\n</main>\n";
    const at = struct {
        fn labels(al: Allocator, s: []const u8, after: []const u8) ![]const Item {
            return complete(al, testing.io, .{ .op = "complete", .path = "/x/S.boink", .text = s, .position = pointAfter(s, after) });
        }
    };
    // The item root of a keyed each: `animate:` with the others.
    const root = try at.labels(a, src, "<li ");
    try testing.expect(hasLabel(root, "animate:") and hasLabel(root, "in:") and hasLabel(root, "onclick"));
    // Not on another element, inside the root, or in an each without a key.
    for ([_][]const u8{ "<p ", "<b ", "<dt " }) |w| {
        const items = try at.labels(a, src, w);
        try testing.expect(hasLabel(items, "in:") and !hasLabel(items, "animate:"));
    }
    // Its kinds and modifiers from the schema.
    const kinds = try at.labels(a, src, "<dd animate:");
    try testing.expect(hasLabel(kinds, "animate:flip"));
    for (kinds) |it| try testing.expect(std.mem.startsWith(u8, it.label, "animate:"));
    const mods = try at.labels(a, src, "animate:flip|");
    try testing.expect(hasLabel(mods, "animate:flip|always") and !hasLabel(mods, "animate:flip|global"));
}

test "lsp_analyze: the allowed words of a typed attribute (T7), from the schema" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nModel : { n : I64 }\n</script>\n<window>\n\t<label weight=\"\" wrap=\"w\" hover:align=\"\" font=\"\">{n}</label>\n</window>\n";
    const req = Request{ .op = "complete", .path = "/x/W.boink", .text = src, .position = pointAfter(src, "weight=\""), .schema = &schemam.dvui };
    const weight = try complete(a, testing.io, req);
    try testing.expectEqual(@as(usize, 2), weight.len);
    try testing.expectEqualStrings("400", weight[0].label);
    try testing.expectEqualStrings("700", weight[1].label);
    var r2 = req;
    r2.position = pointAfter(src, "wrap=\"w");
    const wrap = try complete(a, testing.io, r2);
    try testing.expect(wrap.len == 3 and hasLabel(wrap, "ellipsis"));
    // A pass prefix takes its arg's words; an attribute with no words gets nothing.
    r2.position = pointAfter(src, "hover:align=\"");
    try testing.expect(hasLabel(try complete(a, testing.io, r2), "stretch"));
    r2.position = pointAfter(src, "font=\"");
    try testing.expectEqual(@as(usize, 0), (try complete(a, testing.io, r2)).len);
    // The html schema has no typed attributes.
    var r3 = req;
    r3.schema = &schemam.html;
    try testing.expectEqual(@as(usize, 0), (try complete(a, testing.io, r3)).len);
}

test "lsp_analyze: the words of a typed attribute by element (T11, macos `align`)" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nModel : { n : I64 }\n</script>\n<vstack align=\"\">\n\t<hstack align=\"\"><text-field bezel=\"\" /></hstack>\n</vstack>\n";
    const req = Request{ .op = "complete", .path = "/x/W.boink", .text = src, .position = pointAfter(src, "<vstack align=\""), .schema = &schemam.macos };
    const v = try complete(a, testing.io, req);
    try testing.expect(v.len == 4 and hasLabel(v, "leading") and !hasLabel(v, "top"));
    var r2 = req;
    r2.position = pointAfter(src, "<hstack align=\"");
    const h = try complete(a, testing.io, r2);
    try testing.expect(h.len == 5 and hasLabel(h, "first-baseline") and !hasLabel(h, "leading"));
    r2.position = pointAfter(src, "bezel=\"");
    const b = try complete(a, testing.io, r2);
    try testing.expect(b.len == 2 and hasLabel(b, "rounded"));
}

test "lsp_analyze: definitions of an item, a field, a script function" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const req: Request = .{ .op = "define", .path = "/x/Sample.boink", .text = sample };
    var r = req;
    r.position = pointAfter(sample, "{todo.ti");
    const field = try define(a, testing.io, r);
    try testing.expectEqual(@as(u32, 1), field[0].range.start.line); // `Todo : { ..., title`
    r.position = pointAfter(sample, "{tod");
    const item = try define(a, testing.io, r);
    try testing.expectEqual(@as(u32, 10), item[0].range.start.line);
    r.position = pointAfter(sample, "{lef");
    const func = try define(a, testing.io, r);
    try testing.expectEqual(@as(u32, 5), func[0].range.start.line);
}

test "lsp_analyze: a Model with its closing brace at column 0: no diagnostic, its fields complete and define" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nModel : {\n\tn : U64,\n\n\t# a note\n\tpet : { name : Str },\n}\n\ntotal = 3\n</script>\n\n<p>{n}{total}{pet.name}</p>\n";
    const good = try diagnose(a, "/x/Col0.boink", src);
    try testing.expect(good.parsed);
    try testing.expectEqual(@as(usize, 0), good.diagnostics.len);
    const fields = try complete(a, testing.io, .{ .op = "complete", .path = "/x/Col0.boink", .text = src, .position = pointAfter(src, "{pet.") });
    try testing.expect(hasLabel(fields, "name"));
    const names = try complete(a, testing.io, .{ .op = "complete", .path = "/x/Col0.boink", .text = src, .position = pointAfter(src, "<p>{") });
    for ([_][]const u8{ "n", "pet", "total" }) |n| try testing.expect(hasLabel(names, n));
    const def = try define(a, testing.io, .{ .op = "define", .path = "/x/Col0.boink", .text = src, .position = pointAfter(src, "{pe") });
    try testing.expectEqual(@as(u32, 5), def[0].range.start.line);
    // A `Model` that is no record: the error is at the alias (line 1), not at the `<script>`.
    const bad = "<script lang=\"roc\">\ntotal = 3\n\nModel : List(U64)\n</script>\n\n<p>{total}</p>\n";
    const r = try diagnose(a, "/x/Bad.boink", bad);
    try testing.expectEqualStrings("MODEL", r.diagnostics[0].code);
    try testing.expectEqual(@as(u32, 3), r.diagnostics[0].range.start.line);
}

test "lsp_analyze: `selected` in the body of an {#each ... select=}, from scope.zig" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\<script lang="roc">
        \\Row : { id : Str }
        \\
        \\Model : { rows : List(Row), sel : Str }
        \\</script>
        \\
        \\<ul>
        \\  {#each rows as row (row.id) select={sel}}
        \\    <li class:on={selected}>{row.id}</li>
        \\  {/each}
        \\  <p>{sel}</p>
        \\</ul>
        \\
    ;
    const in_body = try complete(a, testing.io, .{ .op = "complete", .path = "/x/Sel.boink", .text = src, .position = pointAfter(src, "class:on={") });
    try testing.expect(hasLabel(in_body, "selected") and hasLabel(in_body, "row"));
    var n: usize = 0;
    for (in_body) |it| if (std.mem.eql(u8, it.label, "selected")) {
        n += 1;
        try testing.expectEqualStrings("Bool: this item's key is the selected one", it.detail);
    };
    try testing.expectEqual(@as(usize, 1), n);
    const outside = try complete(a, testing.io, .{ .op = "complete", .path = "/x/Sel.boink", .text = src, .position = pointAfter(src, "<p>{") });
    try testing.expect(!hasLabel(outside, "selected") and !hasLabel(outside, "row"));
    const def = try define(a, testing.io, .{ .op = "define", .path = "/x/Sel.boink", .text = src, .position = pointAfter(src, "{selec") });
    try testing.expectEqual(@as(u32, 7), def[0].range.start.line); // the `select=` of the each
    const h = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/Sel.boink", .text = src, .position = pointAfter(src, "{selec") })).?;
    try testing.expect(std.mem.indexOf(u8, h.contents.value, "selected : Bool") != null);
}

test "lsp_analyze: the names of a tuple pattern of an {#each} (IT1) are in scope in its key and body, and not outside" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\<script lang="roc">
        \\User : { name : Str }
        \\
        \\Model : { users : Dict(U64, User), picked : U64 }
        \\</script>
        \\
        \\<ul>
        \\  {#each users as (id, u), i (id)}
        \\    <li onclick={|_| picked = id}>{u.name}{i}</li>
        \\  {/each}
        \\  <p>{picked}</p>
        \\</ul>
        \\
    ;
    const in_body = try complete(a, testing.io, .{ .op = "complete", .path = "/x/Pat.boink", .text = src, .position = pointAfter(src, "{u.name}{") });
    try testing.expect(hasLabel(in_body, "id") and hasLabel(in_body, "u") and hasLabel(in_body, "i"));
    const in_key = try complete(a, testing.io, .{ .op = "complete", .path = "/x/Pat.boink", .text = src, .position = pointAfter(src, "i (") });
    try testing.expect(hasLabel(in_key, "id") and hasLabel(in_key, "u"));
    const outside = try complete(a, testing.io, .{ .op = "complete", .path = "/x/Pat.boink", .text = src, .position = pointAfter(src, "<p>{") });
    try testing.expect(!hasLabel(outside, "id") and !hasLabel(outside, "u"));
    const def = try define(a, testing.io, .{ .op = "define", .path = "/x/Pat.boink", .text = src, .position = pointAfter(src, "{u") });
    try testing.expectEqual(@as(u32, 7), def[0].range.start.line); // the pattern of the each
    const h = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/Pat.boink", .text = src, .position = pointAfter(src, "{u") })).?;
    try testing.expect(std.mem.indexOf(u8, h.contents.value, "(id, u)") != null);
}

test "lsp_analyze: a use of a component checked against its Props and Binds, from its open buffer" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const user =
        \\<script lang="roc">
        \\import Counter
        \\
        \\Model : { total : Counter.Tally }
        \\</script>
        \\
        \\<main>{#if Bool.true}<Counter bind:tally={total} label="Total" />{/if}</main>
        \\
    ;
    const counter = "<script lang=\"roc\" component>\nTally : { count : I64 }\n\nBinds : { tally : Tally }\n\nProps : { label : Str }\n</script>\n\n<b>{label}: {tally.count}</b>\n";
    const renamed = "<script lang=\"roc\" component>\nTally : { count : I64 }\n\nBinds : { tally : Tally }\n\nProps : { title : Str }\n</script>\n\n<b>{title}: {tally.count}</b>\n";
    const rebound = "<script lang=\"roc\" component>\nTally : { count : I64 }\n\nBinds : { t : Tally }\n\nProps : { label : Str }\n</script>\n\n<b>{label}: {t.count}</b>\n";
    const req: Request = .{ .op = "diagnose", .path = "/x/Shop.boink", .text = user, .open = &.{.{ .path = "/x/Counter.boink", .text = counter }} };
    const good = try diagnoseUses(a, testing.io, req);
    try testing.expectEqual(@as(usize, 1), good.uses.len);
    try testing.expectEqualStrings("Counter", std.fs.path.basename(good.uses[0]));
    for (good.diagnostics) |d| try testing.expect(!std.mem.eql(u8, d.code, "COMPONENT PROP"));
    var r2 = req;
    r2.open = &.{.{ .path = "/x/Counter.boink", .text = renamed }};
    const bad = try diagnoseUses(a, testing.io, r2);
    var errs: usize = 0;
    var warns: usize = 0;
    for (bad.diagnostics) |d| if (std.mem.eql(u8, d.code, "COMPONENT PROP")) {
        if (d.severity == 1) errs += 1 else warns += 1;
        try testing.expectEqualStrings("boink", d.source); // boink's own message (scope.zig `checkUses`)
        try testing.expectEqual(@as(u32, 6), d.range.start.line);
    };
    try testing.expectEqual(@as(usize, 1), errs); // `title` not given
    try testing.expectEqual(@as(usize, 1), warns); // `label` not a prop
    // CB1: the bindable prop renamed: `bind:tally` binds no bindable prop, and `t` is not bound.
    r2.open = &.{.{ .path = "/x/Counter.boink", .text = rebound }};
    var berrs: usize = 0;
    for ((try diagnoseUses(a, testing.io, r2)).diagnostics) |d| if (std.mem.eql(u8, d.code, "COMPONENT PROP")) {
        try testing.expectEqual(@as(u8, 1), d.severity);
        berrs += 1;
    };
    try testing.expectEqual(@as(usize, 2), berrs);
}

test "lsp_analyze: a file of an npm package that is not there, for a page of an app and for a route" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var t: @import("plugin_path.zig").TestTree = try .make(a, &.{ "app/app.roc", "app/routes/a/Page.boink", "app/node_modules/icons/sun.svg" }, &.{});
    defer t.tmp.cleanup();
    const script = "<script lang=\"roc\">\nModel : { n : U64 }\n</script>\n\n";
    // The code of the message, "" for none.
    for ([_][3][]const u8{
        .{ "Page.boink", "node_modules/icons/sun.svg", "" },
        .{ "Page.boink", "node_modules/icons/son.svg", "NPM FILE" },
        .{ "routes/a/Page.boink", "../../node_modules/icons/sun.svg", "" },
        .{ "routes/a/Page.boink", "../../node_modules/icons/son.svg", "NPM FILE" },
        .{ "Page.boink", "node_modules/none/a.svg", "NPM FILE" },
        // `boink check` installs these.
        .{ "Page.boink", ".boink/node_modules/none/a.svg", "NPM MISSING" },
        .{ "routes/a/Page.boink", "../../.boink/node_modules/none/a.svg", "NPM MISSING" },
    }) |c| {
        const path = try std.fs.path.join(a, &.{ t.app, c[0] });
        const text = try std.mem.concat(a, u8, &.{ script, "<img src=\"", c[1], "\" alt=\"\">\n" });
        var found: []const u8 = "";
        for ((try diagnoseUses(a, testing.io, .{ .op = "diagnose", .path = path, .text = text })).diagnostics) |d| if (std.mem.startsWith(u8, d.code, "NPM ")) {
            try testing.expectEqual(@as(u32, 4), d.range.start.line);
            try testing.expectEqual(!std.mem.eql(u8, d.code, "NPM MISSING"), d.severity == 1);
            found = d.code;
        };
        try testing.expectEqualStrings(c[2], found);
    }
}

test "lsp_analyze: a focus call's unknown literal id (KT4), the ids of a component from its open buffer" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const user =
        \\<script lang="roc">
        \\import core.Ctx
        \\import Panel
        \\
        \\Model : { p : I64 }
        \\</script>
        \\
        \\<main><Panel bind:n={p} /><button onclick={|_, ctx| ctx.focus!("#innr")}>f</button></main>
        \\
    ;
    const panel = "<script lang=\"roc\" component>\nBinds : { n : I64 }\n</script>\n\n<input id=\"inner\" />\n";
    const req: Request = .{ .op = "diagnose", .path = "/x/Page.boink", .text = user, .open = &.{.{ .path = "/x/Panel.boink", .text = panel }} };
    const bad = try diagnoseUses(a, testing.io, req);
    var n: usize = 0;
    for (bad.diagnostics) |d| if (std.mem.eql(u8, d.code, "UNKNOWN ID")) {
        n += 1;
        try testing.expectEqual(@as(u8, 1), d.severity);
        try testing.expectEqual(@as(u32, 7), d.range.start.line);
        try testing.expect(std.mem.endsWith(u8, d.message, "Did you mean `#inner`?"));
    };
    try testing.expectEqual(@as(usize, 1), n);
    var r2 = req;
    r2.text = try std.mem.replaceOwned(u8, a, user, "#innr", "#inner");
    for ((try diagnoseUses(a, testing.io, r2)).diagnostics) |d| try testing.expect(!std.mem.eql(u8, d.code, "UNKNOWN ID"));
}

test "lsp_analyze: `lazy` and `onrange=` of a lazy each (WN2): the schema's doc, the explain rows, the options" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\<script lang="roc">
        \\Row : { id : U64, name : Str }
        \\
        \\Model : { rows : List(Row), shown : Lazy.Shown }
        \\</script>
        \\
        \\<div>
        \\  {#each rows as row (row.id) lazy={{ initial: 20, }} onrange={|r| shown = r}}
        \\    <p>{row.name}</p>
        \\  {/each}
        \\</div>
        \\
    ;
    const kw = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/Lazy.boink", .text = src, .position = pointAfter(src, "(row.id) la") })).?;
    for ([_][]const u8{ "**`lazy`** a lazy list", "`initial`", "`overscan`", "`stripe`" }) |want|
        if (std.mem.indexOf(u8, kw.contents.value, want) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ want, kw.contents.value });
            return error.TestUnexpectedResult;
        };
    const on = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/Lazy.boink", .text = src, .position = pointAfter(src, "onrang") })).?;
    try testing.expect(std.mem.indexOf(u8, on.contents.value, "**`onrange=`**") != null and std.mem.indexOf(u8, on.contents.value, "r : Lazy.Shown") != null);
    // The options complete inside the braces of `lazy={{ ... }}`, and the model's names do not.
    const opts = try complete(a, testing.io, .{ .op = "complete", .path = "/x/Lazy.boink", .text = src, .position = pointAfter(src, "lazy={{ initial: 20, ") });
    try testing.expect(hasLabel(opts, "initial") and hasLabel(opts, "overscan") and hasLabel(opts, "stripe") and !hasLabel(opts, "rows"));
    // Outside them (the handler) the names of the model.
    const body = try complete(a, testing.io, .{ .op = "complete", .path = "/x/Lazy.boink", .text = src, .position = pointAfter(src, "onrange={|r| sh") });
    try testing.expect(hasLabel(body, "shown") and !hasLabel(body, "initial"));
    // A target with no lazy entry says so (iOS has none).
    const none = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/Lazy.boink", .text = src, .position = pointAfter(src, "(row.id) la"), .schema = &schemam.ios })).?;
    try testing.expect(std.mem.indexOf(u8, none.contents.value, "the ios schema has no lazy list yet") != null);
}

test "lsp_analyze: `delay=` and `key=` of an `{#await}` (RT14): the hover and the completion" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\<script lang="roc">
        \\import core.Io
        \\
        \\Model : { q : Str, wait_ms : U64 }
        \\
        \\find! : Str, Io({}) => Try(Str, [Canceled])
        \\find! = |q, _io| Ok(q)
        \\</script>
        \\
        \\<div>
        \\  {#await |io| find!(q, io) key={q} delay={wait_ms}}<p>x</p>{/await}
        \\</div>
        \\
    ;
    const d = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/D.boink", .text = src, .position = pointAfter(src, "} del") })).?;
    try testing.expect(std.mem.indexOf(u8, d.contents.value, "**`delay=`**") != null and std.mem.indexOf(u8, d.contents.value, "View.await_delayed") != null);
    const k = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/D.boink", .text = src, .position = pointAfter(src, "io) ke") })).?;
    try testing.expect(std.mem.indexOf(u8, k.contents.value, "**`key=`**") != null);
    const items = try complete(a, testing.io, .{ .op = "complete", .path = "/x/D.boink", .text = src, .position = pointAfter(src, "find!(q, io) ") });
    try testing.expect(hasLabel(items, "delay") and hasLabel(items, "key"));
}

test "lsp_analyze: a form bind (FM3): the hover lists what boink adds; FORM PATH and TYPED ATTRIBUTE as diagnostics" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\<script lang="roc">
        \\import core.Form
        \\
        \\Draft := { email : Str, agree : Bool }.{
        \\    check : Draft -> Form.Report({}, [Required])
        \\    check = |_| { output: Ok({}), hints: [] }
        \\}
        \\
        \\Model : { signup : Form(Draft, [Required]) }
        \\</script>
        \\
        \\<form onsubmit={|_| signup = signup.touch("")}>
        \\  <input bind:value={signup.draft.email} />
        \\  <input type="checkbox" bind:checked={signup.draft.agree} />
        \\  <p>{if (signup.state == Sending) "..." else ""}</p>
        \\</form>
        \\
    ;
    const h = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/Signup.boink", .text = src, .position = pointAfter(src, "bind:value={signup.dr") })).?;
    for ([_][]const u8{ "**form** `signup \"email\": edit, touch on blur, aria-invalid, name, required, minlength, maxlength` writes `signup`", "**hole** `aria-invalid` reads `signup`", "**handler** `form touch (blur), no list` writes `signup`" }) |want|
        if (std.mem.indexOf(u8, h.contents.value, want) == null) {
            std.debug.print("missing {s} in:\n{s}\n", .{ want, h.contents.value });
            return error.TestUnexpectedResult;
        };
    const hc = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/Signup.boink", .text = src, .position = pointAfter(src, "bind:checked={signup.dr") })).?;
    try testing.expect(std.mem.indexOf(u8, hc.contents.value, "**form** `signup \"agree\": edit, touch, aria-invalid, name, required` writes `signup`") != null);
    // A mistyped key, and a string where a `Bool` goes: boink's errors as diagnostics.
    const bad = try std.mem.replaceOwned(u8, a, src, "<p>{if", "<p>{signup.issues(\"emial\").len()}{if");
    const r = try diagnose(a, "/x/Signup.boink", bad);
    try testing.expectEqualStrings("FORM PATH", r.diagnostics[0].code);
    const aria = try std.mem.replaceOwned(u8, a, src, "<input bind:value", "<input aria-invalid=\"false\" bind:value");
    const r2 = try diagnose(a, "/x/Signup.boink", aria);
    try testing.expectEqualStrings("TYPED ATTRIBUTE", r2.diagnostics[0].code);
}

test "lsp_analyze: the hover of a `{:case}` payload (JF5): its type from the union, else its pattern" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nState : [Loading(Str), Loaded(Str, U64), Failed(Str), Idle]\nModel : { quote : State }\n</script>\n<div>{#match quote}{:case Loaded(title, words)}<p>{words.to_str()}</p>{:case Failed(e) | Loading(e)}<i>{e}</i>{:case Idle}<b>idle</b>{/match}</div>\n";
    const h = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/M.boink", .text = src, .position = pointAfter(src, "{word") })).?;
    if (std.mem.indexOf(u8, h.contents.value, "words : U64") == null) {
        std.debug.print("hover lacks the type: {s}\n", .{h.contents.value});
        return error.TestUnexpectedResult;
    }
    // An or-pattern: no one tag, so the hover gives the pattern.
    const o = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/M.boink", .text = src, .position = pointAfter(src, "<i>{") })).?;
    if (std.mem.indexOf(u8, o.contents.value, "a payload of `{:case Failed(e) | Loading(e)}`") == null) {
        std.debug.print("hover lacks the pattern: {s}\n", .{o.contents.value});
        return error.TestUnexpectedResult;
    }
}

test "lsp_analyze: the value form {@render e} (R4, PV11): hover and completion" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nimport core.Ctx\nimport html.Html\nModel : { title : Str, items : List(Str), other : U64 }\ncard : Str, List(Str) -> View({})\ncard = |t, xs| Html.el(\"div\", [], [Html.text(t)])\n</script>\n<main>{@render card(title, items)}{@render card(title, items) key={other}}</main>\n";
    const Case = struct { at: []const u8, want: []const u8 };
    for ([_]Case{
        .{ .at = "{@render card(ti", .want = "title : Str" },
        .{ .at = "{@render ca", .want = "card : Str, List(Str) -> View({})" },
        .{ .at = "{@render ca", .want = "a view value (`View({})`), built again when its reads change" },
        .{ .at = "{@render ca", .want = "**view** `{@render} value (R4), key (title, items)` reads `title`, `items`" },
        .{ .at = "{@render card(title, items) key={ot", .want = "other : U64" },
    }) |c| {
        const h = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/M.boink", .text = src, .position = pointAfter(src, c.at) })) orelse {
            std.debug.print("no hover after {s}\n", .{c.at});
            return error.TestUnexpectedResult;
        };
        if (std.mem.indexOf(u8, h.contents.value, c.want) == null) {
            std.debug.print("hover after {s} lacks {s}: {s}\n", .{ c.at, c.want, h.contents.value });
            return error.TestUnexpectedResult;
        }
    }
    // Completion inside `e`, as in a hole: the names of the model; and after `.` its fields.
    const items = try complete(a, testing.io, .{ .op = "complete", .path = "/x/M.boink", .text = src, .position = pointAfter(src, "<main>{@render card(ti") });
    try testing.expect(hasLabel(items, "title") and hasLabel(items, "items") and hasLabel(items, "other"));
}

test "lsp_analyze: typed snippet parameters (P3a, TS5): hover and completion" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "<script lang=\"roc\">\nimport core.Ctx\nRow : { id : U64, name : Str }\nModel : { rows : List(Row) }\n</script>\n{#snippet line(r : Row, label)}<li>{label}{r.name}</li>{/snippet}\n{#snippet pick(x : Ro)}<b>x</b>{/snippet}\n<main>{#each rows as it (it.id)}{@render line(it, \"a\")}{/each}</main>\n";
    const Case = struct { at: []const u8, want: []const u8 };
    for ([_]Case{
        .{ .at = "<li>{lab", .want = "inferred at each use" },
        .{ .at = "{label}{r", .want = "r : Row" },
        .{ .at = "{r.na", .want = "r.name : Str" },
        .{ .at = "{@render li", .want = "line(r : Row, label)" },
    }) |c| {
        const h = (try hover(a, testing.io, .{ .op = "hover", .path = "/x/M.boink", .text = src, .position = pointAfter(src, c.at) })) orelse {
            std.debug.print("no hover after {s}\n", .{c.at});
            return error.TestUnexpectedResult;
        };
        if (std.mem.indexOf(u8, h.contents.value, c.want) == null) {
            std.debug.print("hover after {s} lacks {s}: {s}\n", .{ c.at, c.want, h.contents.value });
            return error.TestUnexpectedResult;
        }
    }
    // Completion in the annotation: the type names in scope, no value names.
    const items = try complete(a, testing.io, .{ .op = "complete", .path = "/x/M.boink", .text = src, .position = pointAfter(src, "pick(x : Ro") });
    var row = false;
    var str = false;
    var field = false;
    for (items) |it| {
        row = row or std.mem.eql(u8, it.label, "Row");
        str = str or std.mem.eql(u8, it.label, "Str");
        field = field or std.mem.eql(u8, it.label, "rows");
    }
    try testing.expect(row and str and !field);
}

test "lsp_analyze: slots (JF7): the hover of a slot argument and of a slot's render, the definition of a slot" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const page = "<script lang=\"roc\">\nimport Items\nModel : { n : U64, it : Items.Binds }\n</script>\n<main><Items bind:items={it.items}>{#snippet row(item, i)}<b>{item}{n}{i}</b><u>{item.name}</u>{#each item.tags as tg}<s>{tg}</s>{/each}{/snippet}</Items></main>\n{#snippet own(x)}<i>{x}</i>{/snippet}\n";
    const items = "<script lang=\"roc\" component>\nRow : { id : U64, name : Str, tags : List(Str) }\nBinds : { items : List(Row) }\n</script>\n<ul>{#each items as it, k (it.id)}<li>{@render row(it, k + 1)}</li>{/each}{@render children()}</ul>\n";
    const req: Request = .{ .op = "hover", .path = "/x/Page.boink", .text = page, .open = &.{.{ .path = "/x/Items.boink", .text = items }} };
    const Case = struct { at: []const u8, want: []const u8 };
    // An argument that is a path in the component has its type; the names around the use are in scope.
    for ([_]Case{
        .{ .at = "<b>{it", .want = "item : Row" },
        .{ .at = "<b>{it", .want = "argument 1 of the slot `row` of `Items`: `it` of `row(it, k + 1)` in Items.boink" },
        .{ .at = "{n}{", .want = "argument 2 of the slot `row` of `Items`: `k + 1` of" },
        .{ .at = "{item}{", .want = "n : U64" },
        // K2: a field of a slot argument, and an item of an each over one.
        .{ .at = "<u>{item.na", .want = "item.name : Str" },
        .{ .at = "<u>{it", .want = "item : Row" },
        .{ .at = "<s>{t", .want = "tg : Str" },
        .{ .at = "<i>{", .want = "`x`: parameter 1 of `{#snippet own}`" },
    }) |c| {
        var r = req;
        r.position = pointAfter(page, c.at);
        const h = (try hover(a, testing.io, r)) orelse {
            std.debug.print("no hover after {s}\n", .{c.at});
            return error.TestUnexpectedResult;
        };
        if (std.mem.indexOf(u8, h.contents.value, c.want) == null) {
            std.debug.print("hover after {s} lacks {s}: {s}\n", .{ c.at, c.want, h.contents.value });
            return error.TestUnexpectedResult;
        }
    }
    // An argument that is not a path has no type.
    var r2 = req;
    r2.position = pointAfter(page, "{n}{");
    try testing.expect(std.mem.indexOf(u8, (try hover(a, testing.io, r2)).?.contents.value, "```roc") == null);
    // In the component: the name of a slot in its render.
    const creq: Request = .{ .op = "hover", .path = "/x/Items.boink", .text = items };
    for ([_]Case{
        .{ .at = "{@render ro", .want = "`row`: a slot of this component: a `{#snippet row(...)}` at a use, with 2 parameter(s)" },
        .{ .at = "{@render chil", .want = "`children`: a slot of this component: the content between the tags of a use" },
        .{ .at = "{@render row(i", .want = "it : Row" },
    }) |c| {
        var r = creq;
        r.position = pointAfter(items, c.at);
        const h = (try hover(a, testing.io, r)) orelse {
            std.debug.print("no hover after {s}\n", .{c.at});
            return error.TestUnexpectedResult;
        };
        if (std.mem.indexOf(u8, h.contents.value, c.want) == null) {
            std.debug.print("hover after {s} lacks {s}: {s}\n", .{ c.at, c.want, h.contents.value });
            return error.TestUnexpectedResult;
        }
    }
    // Definitions: the name of a slot's snippet at a use is the render in the component; a
    // slot argument is the snippet's parameter.
    var d = req;
    d.op = "define";
    d.position = pointAfter(page, "{#snippet ro");
    const slot = try define(a, testing.io, d);
    try testing.expectEqual(@as(usize, 1), slot.len);
    try testing.expectEqualStrings("/x/Items.boink", slot[0].path);
    try testing.expectEqual(@as(u32, 4), slot[0].range.start.line);
    try testing.expectEqual(@as(u32, @intCast(std.mem.indexOf(u8, "<ul>{#each items as it, k (it.id)}<li>{@render row(", "row(").?)), slot[0].range.start.character);
    d.position = pointAfter(page, "<b>{it");
    const param = try define(a, testing.io, d);
    try testing.expectEqual(@as(usize, 1), param.len);
    try testing.expectEqualStrings("/x/Page.boink", param[0].path);
    try testing.expectEqual(@as(u32, @intCast(std.mem.indexOf(u8, "<main><Items bind:items={it.items}>{#snippet row(item", "(item").? + 1)), param[0].range.start.character);
    // K2: a field of a slot argument is the field of the component's type; completion after
    // the argument gives the fields.
    d.position = pointAfter(page, "<u>{item.na");
    const field = try define(a, testing.io, d);
    try testing.expectEqual(@as(usize, 1), field.len);
    try testing.expectEqualStrings("/x/Items.boink", field[0].path);
    try testing.expectEqual(@as(u32, 1), field[0].range.start.line);
    var c = req;
    c.op = "complete";
    c.position = pointAfter(page, "<u>{item.");
    const fields = try complete(a, testing.io, c);
    try testing.expect(hasLabel(fields, "name") and hasLabel(fields, "tags"));
}

test "lsp_analyze: the tag of a component of a .js file goes to the file" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const page = "<script lang=\"roc\">\nimport Chart\nModel : { n : U64 }\n</script>\n<Chart n={n} />\n";
    const to = try define(arena.allocator(), testing.io, .{ .op = "definition", .path = "/x/Page.boink", .text = page, .position = pointAfter(page, "<Cha"), .open = &.{.{ .path = "/x/Chart.js", .text = "export default () => {};" }} });
    try testing.expectEqual(@as(usize, 1), to.len);
    try testing.expectEqualStrings("/x/Chart.js", to[0].path);
}
