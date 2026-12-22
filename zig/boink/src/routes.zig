//! The route scan (RT3, docs/TEMPLATES_DESIGN.md 4.6 "Pages and layouts"): the `routes/` tree
//! of an app becomes route files with their names (gen `Route`, RT2), the module `Route.roc`
//! (one tag per page, `parse` and `href`) and the router template `Routes.boink`.
//!
//! A directory is a URL segment: `about/` a static one, `[slug]/` a `Str` parameter,
//! `[id=U64]/` a typed one (`U8` to `U64`, `I8` to `I64`, or a type module of the app with
//! `from_str` and `to_str`), `[[lang]]/` an optional one (`Try(T, [Missing])`), `[...rest]/`
//! the rest of the path (`List(Str)`, last), `(group)/` a layout level with no segment. The
//! role files are `Page.boink` (a URL) and `Layout.boink` (wraps what is below it). Any other
//! file there is ROUTE FILE; two pages that match the same URLs are ROUTE CLASH; a name that
//! makes no Roc tag, module or record field is ROUTE NAME; a bad parameter is ROUTE PARAM. A
//! role file may be a variant for one target (NV9): `Page.<name>.boink` with the name `web`
//! (web and Blitz), `mobile` (Android and iOS), `android` or `ios`. The build takes the file of
//! its target, then the `mobile` one, then `Page.boink`; a directory with pages for other targets
//! only is ROUTE VARIANT, and a layout with no file for the target is no layout there. A
//! tree whose pages do not match every URL gets the tag `NotFound(Str)` and the warning
//! ROUTE FALLBACK.
//!
//! The text made here is plain Roc and `.boink`: what an app could write by hand on top of
//! `core.Router` (the router without files).

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const gen = @import("gen.zig");
const parse = @import("parse.zig");
const diagm = @import("diag.zig");
const lex = @import("lex.zig");
const schemam = @import("schema.zig");
const pluginm = @import("plugin.zig");
const hostsm = @import("hosts.zig");

/// The directory of the tree, next to `app.roc`.
pub const dir_name = "routes";

/// The modules the scan makes: `Route.roc` (`Route`) and the router template (`Routes`).
pub const route_module = "Route";
pub const routes_module = "Routes";

/// A file of the tree: its path from the app directory (`routes/posts/Page.boink`, `/`
/// between names) and its text (`.boink` files; "" for others).
pub const Entry = struct { rel: []const u8, text: []const u8 };

pub const Options = struct {
    /// The `web` of `Build.roc` (RT16a): the base path or `#` is the prefix of every URL.
    web: pluginm.Web = .{},
    /// The type modules of the app directory (`Slug` for `Slug.roc`): the types a parameter
    /// may name besides the integers.
    modules: []const []const u8 = &.{},
    /// The frontend: its neutral group is the router template's root element.
    schema: *const schemam.Schema = &schemam.html,
};

pub const Msg = struct {
    /// The file, from the app directory, and its text (the source line of the message).
    rel: []const u8,
    src: []const u8,
    kind: enum { err, warning },
    pos: u32 = 0,
    title: []const u8,
    body: []const u8,
};

/// A route file and what it compiles with.
pub const File = struct {
    rel: []const u8,
    src: []const u8,
    /// `RoutesPostsIdPage`: the module of `routes/posts/[id=U64]/Page.boink`.
    module: []const u8,
    route: gen.Route,
};

pub const Tree = struct {
    files: []const File = &.{},
    /// The target of the scan, as the messages name it (`web`, `android`).
    target: []const u8 = "",
    /// `Route.roc` and `Routes.boink` (empty after an error).
    route_roc: []const u8 = "",
    routes_boink: []const u8 = "",
    /// The URL paths of the static routes (`/about`, `/docs/api`; not `/`), sorted: the pages
    /// a static host serves from a file of their own (RT16b). A page with a parameter has none; a path that ends in `[...rest]` has its path without the rest, and
    /// `[[lang]]/docs` has `/docs`.
    statics: []const []const u8 = &.{},
    /// The patterns of the URLs a host answers with the shell (RT16g): the variants with a
    /// parameter or a rest, in the order of priority. The root `[...path]` has none (it is the
    /// not-found page).
    dynamics: []const hostsm.Pattern = &.{},
    messages: []const Msg = &.{},
    errors: u32 = 0,

    pub fn byModule(t: *const Tree, module: []const u8) ?*const File {
        for (t.files) |*f| if (std.mem.eql(u8, f.module, module)) return f;
        return null;
    }

    pub fn byRel(t: *const Tree, rel: []const u8) ?*const File {
        for (t.files) |*f| if (std.mem.eql(u8, f.rel, rel)) return f;
        return null;
    }

    /// The messages in Roc's format; each file named from `app_dir` (`.`: as is).
    pub fn print(t: *const Tree, a: Allocator, app_dir: []const u8) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        for (t.messages) |m| {
            var d: diagm.Diag = .{ .gpa = a, .file = try shown(a, app_dir, m.rel), .src = m.src };
            switch (m.kind) {
                .err => switch (d.report(m.pos, m.title, "{s}", .{m.body})) {
                    error.Reported => {},
                    error.OutOfMemory => return error.OutOfMemory,
                },
                .warning => try d.warn(m.pos, m.title, "{s}", .{m.body}),
            }
            try out.appendSlice(a, d.out.items);
        }
        return out.items;
    }
};

/// `rel` as the user names it: under `app_dir` unless that is `.`.
pub fn shown(a: Allocator, app_dir: []const u8, rel: []const u8) ![]const u8 {
    if (std.mem.eql(u8, app_dir, ".") or app_dir.len == 0) return rel;
    return std.fs.path.join(a, &.{ app_dir, rel });
}

/// The app directory of a route file's path (`app/routes/posts/Page.boink` gives `app`,
/// `routes/Page.boink` gives `.`) and the file's path from it; null when no directory of
/// the path is `routes`.
pub fn appOf(path: []const u8) ?struct { app_dir: []const u8, rel: []const u8 } {
    var at: usize = 0;
    var found: ?usize = null;
    var it = std.mem.splitScalar(u8, path, '/');
    while (it.next()) |part| {
        if (found == null and std.mem.eql(u8, part, dir_name) and it.index != null) found = at;
        at += part.len + 1;
    }
    const k = found orelse return null;
    return .{ .app_dir = if (k == 0) "." else path[0 .. k - 1], .rel = path[k..] };
}

/// The files of `<app_dir>/routes/`, each `.boink` with its text, sorted; null when there
/// is no such directory.
pub fn readDisk(a: Allocator, io: Io, app_dir: []const u8) !?[]const Entry {
    const root = try std.fs.path.join(a, &.{ app_dir, dir_name });
    var d = Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch return null;
    d.close(io);
    var out: std.ArrayList(Entry) = .empty;
    try walk(a, io, app_dir, dir_name, &out);
    std.mem.sort(Entry, out.items, {}, struct {
        fn lt(_: void, x: Entry, y: Entry) bool {
            return std.mem.lessThan(u8, x.rel, y.rel);
        }
    }.lt);
    return out.items;
}

fn walk(a: Allocator, io: Io, app_dir: []const u8, rel: []const u8, out: *std.ArrayList(Entry)) !void {
    var d = Io.Dir.cwd().openDir(io, try std.fs.path.join(a, &.{ app_dir, rel }), .{ .iterate = true }) catch return;
    defer d.close(io);
    var it = d.iterate();
    while (try it.next(io)) |e| {
        if (e.name.len == 0 or e.name[0] == '.') continue;
        const sub = try std.fmt.allocPrint(a, "{s}/{s}", .{ rel, e.name });
        switch (e.kind) {
            .directory => try walk(a, io, app_dir, sub, out),
            .file, .sym_link => {
                const text = if (std.mem.endsWith(u8, e.name, ".boink"))
                    d.readFileAlloc(io, e.name, a, .limited(16 << 20)) catch ""
                else
                    "";
                try out.append(a, .{ .rel = sub, .text = text });
            },
            else => {},
        }
    }
}

// ---- file variants (NV9) ----

const Role = gen.Route.Role;

/// A role file's name: its role, and the variant name ("" for `Page.boink` and `Layout.boink`).
const RoleName = struct { role: Role, variant: []const u8 };

const variant_names = [_][]const u8{ "web", "mobile", "android", "ios" };

fn roleName(base: []const u8) ?RoleName {
    const stem = if (std.mem.endsWith(u8, base, ".boink")) base[0 .. base.len - ".boink".len] else return null;
    const dot = std.mem.indexOfScalar(u8, stem, '.');
    const head = stem[0 .. dot orelse stem.len];
    const role: Role = if (std.mem.eql(u8, head, "Page")) .page else if (std.mem.eql(u8, head, "Layout")) .layout else return null;
    const d = dot orelse return .{ .role = role, .variant = "" };
    for (variant_names) |v| if (std.mem.eql(u8, v, stem[d + 1 ..])) return .{ .role = role, .variant = v };
    return null;
}

/// The variant names that a target takes, the first first; `Page.boink` comes after them.
fn variantsOf(sc: *const schemam.Schema) []const []const u8 {
    if (std.mem.eql(u8, sc.name, "android")) return &.{ "android", "mobile" };
    if (std.mem.eql(u8, sc.name, "ios")) return &.{ "ios", "mobile" };
    // Blitz draws the HTML elements, so it takes the files of the web.
    if (std.mem.eql(u8, sc.name, "html") or std.mem.eql(u8, sc.name, "blitz")) return &.{"web"};
    return &.{};
}

/// The place of a variant in the choice of `sc` (less is better); null: not for this target.
fn rankOf(variant: []const u8, sc: *const schemam.Schema) ?usize {
    const list = variantsOf(sc);
    if (variant.len == 0) return list.len;
    for (list, 0..) |v, k| if (std.mem.eql(u8, v, variant)) return k;
    return null;
}

fn targetName(sc: *const schemam.Schema) []const u8 {
    return if (std.mem.eql(u8, sc.name, "html")) "web" else sc.name;
}

fn dirOf(rel: []const u8) []const u8 {
    return rel[0 .. std.mem.lastIndexOfScalar(u8, rel, '/') orelse 0];
}

/// Whether a build for `sc` takes the role file `rel`, beside the files `entries`.
fn takes(entries: []const Entry, rel: []const u8, sc: *const schemam.Schema) bool {
    const n = roleName(std.fs.path.basenamePosix(rel)) orelse return false;
    const r = rankOf(n.variant, sc) orelse return false;
    for (entries) |e| {
        if (!std.mem.eql(u8, dirOf(e.rel), dirOf(rel))) continue;
        const m = roleName(std.fs.path.basenamePosix(e.rel)) orelse continue;
        if (m.role == n.role) if (rankOf(m.variant, sc)) |q| if (q < r) return false;
    }
    return true;
}

/// The target that the editor checks the route file `rel` for: the app's (`app_sc`) when its
/// build takes the file, else the first target that does (`Page.ios.boink` in an app for
/// Android, `Page.web.boink` beside `Page.mobile.boink` with no `app.roc`).
pub fn targetFor(entries: []const Entry, rel: []const u8, app_sc: *const schemam.Schema) *const schemam.Schema {
    for ([_]*const schemam.Schema{ app_sc, &schemam.html, &schemam.android, &schemam.ios, &schemam.macos }) |sc|
        if (takes(entries, rel, sc)) return sc;
    return app_sc;
}

/// The name of a file variant (`routes/Page.ios.boink`), or of a `Page.boink` or `Layout.boink`
/// for which the scan of `t` took another file of its directory: `boink emit` has no module of it.
pub fn leftOut(t: *const Tree, rel: []const u8) bool {
    const n = roleName(std.fs.path.basenamePosix(rel)) orelse return false;
    if (n.variant.len > 0) return true;
    for (t.files) |f| if (std.mem.eql(u8, dirOf(f.rel), dirOf(rel)) and f.route.role == n.role) return true;
    return false;
}

/// Whether `base` is the name of a route file, a variant or not.
pub fn isRoleFile(base: []const u8) bool {
    return roleName(base) != null;
}

/// The type modules of `app_dir` (`Slug.roc` gives `Slug`), for parameter types.
pub fn appModules(a: Allocator, io: Io, app_dir: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var d = Io.Dir.cwd().openDir(io, app_dir, .{ .iterate = true }) catch return out.items;
    defer d.close(io);
    var it = d.iterate();
    while (try it.next(io)) |e| {
        if (!(e.kind == .file or e.kind == .sym_link) or !std.mem.endsWith(u8, e.name, ".roc")) continue;
        const stem = e.name[0 .. e.name.len - ".roc".len];
        if (stem.len > 0 and std.ascii.isUpper(stem[0])) try out.append(a, try a.dupe(u8, stem));
    }
    return out.items;
}

// ---- the tree ----

const Kind = enum { static, param, optional, rest, group };

/// A directory as a segment. `name`: the static text, the parameter or the group name;
/// `ty`: a parameter's type, "" for `Str`.
const Seg = struct { kind: Kind, name: []const u8, ty: []const u8 = "" };

const Param = struct { name: []const u8, kind: Kind, ty: []const u8 };

/// What a route file declares: its `Model` fields (null: no `Model`), `guard`, `screen` (NV8: how a
/// page opens on the native stack) and `tabs` (NV11: the tabs of the root layout).
const Info = struct { fields: ?[]const parse.Field = null, guard: bool = false, screen: bool = false, tabs: bool = false };

const FileX = struct {
    rel: []const u8,
    src: []const u8,
    node: usize,
    role: Role,
    info: Info = .{},
    module: []const u8 = "",
};

const Node = struct {
    rel: []const u8,
    name: []const u8,
    parent: ?usize,
    seg: ?Seg = null,
    page: ?usize = null,
    layout: ?usize = null,
    kids: std.ArrayList(usize) = .empty,
    bad: bool = false,
    /// The segments from the root (groups included), the parameters among them.
    segs: []const Seg = &.{},
    params: []const Param = &.{},
    /// With a layout: its state name (`posts`, `root`), its key in `Layouts` and its tree tag.
    state: []const u8 = "",
    key: []const u8 = "",
    tree_tag: []const u8 = "",
};

const Scan = struct {
    a: Allocator,
    opts: Options,
    nodes: std.ArrayList(Node) = .empty,
    files: std.ArrayList(FileX) = .empty,
    msgs: std.ArrayList(Msg) = .empty,
    errors: u32 = 0,
    entries: []const Entry = &.{},

    fn err(s: *Scan, rel: []const u8, src: []const u8, title: []const u8, comptime fmt: []const u8, args: anytype) !void {
        s.errors += 1;
        try s.msgs.append(s.a, .{ .rel = rel, .src = src, .kind = .err, .title = title, .body = try std.fmt.allocPrint(s.a, fmt, args) });
    }

    fn fileErr(s: *Scan, f: usize, title: []const u8, comptime fmt: []const u8, args: anytype) !void {
        try s.err(s.files.items[f].rel, s.files.items[f].src, title, fmt, args);
    }

    fn nodeOf(s: *Scan, rel: []const u8, parent: ?usize) !usize {
        for (s.nodes.items, 0..) |n, k| if (std.mem.eql(u8, n.rel, rel)) return k;
        const name = if (std.mem.lastIndexOfScalar(u8, rel, '/')) |k| rel[k + 1 ..] else "";
        try s.nodes.append(s.a, .{ .rel = rel, .name = name, .parent = parent });
        const k = s.nodes.items.len - 1;
        if (parent) |p| try s.nodes.items[p].kids.append(s.a, k);
        return k;
    }

    /// The first route file at or below node `k`: where a message about its directory goes.
    fn firstFile(s: *Scan, k: usize) ?usize {
        const n = s.nodes.items[k];
        if (n.layout) |f| return f;
        if (n.page) |f| return f;
        for (n.kids.items) |c| if (s.firstFile(c)) |f| return f;
        return null;
    }

    fn done(s: *Scan, files: []const File, route_roc: []const u8, routes_boink: []const u8) Tree {
        return .{ .files = files, .target = targetName(s.opts.schema), .route_roc = route_roc, .routes_boink = routes_boink, .messages = s.msgs.items, .errors = s.errors };
    }

    fn markBad(s: *Scan, k: usize) void {
        s.nodes.items[k].bad = true;
        for (s.nodes.items[k].kids.items) |c| s.markBad(c);
    }
};

const Variant = struct {
    page: usize, // file index
    items: []const Item,
};

const Item = struct {
    cls: enum { static, str, typed, rest },
    /// Static text, or the type of a typed parameter.
    text: []const u8 = "",
    /// The parameter's index in its page's parameters.
    param: usize = 0,
    opt: bool = false,

    fn rank(i: Item) u8 {
        return switch (i.cls) {
            .static => 0,
            .typed => if (i.opt) 3 else 1,
            .str => if (i.opt) 4 else 2,
            .rest => 5,
        };
    }

    fn sameClass(x: Item, y: Item) bool {
        if (x.cls != y.cls) return false;
        return switch (x.cls) {
            .static, .typed => std.mem.eql(u8, x.text, y.text),
            .str, .rest => true,
        };
    }
};

/// A page as the generator needs it.
const PageX = struct {
    file: usize,
    tag: []const u8,
    params: []const Param,
    /// The layouts from the root down to the page's own (nodes with a `Layout.boink`).
    chain: []const usize,
    variants: std.ArrayList(Variant) = .empty,
};

const words_sep = "-_.~";

/// The words of a name: split at `-`, `_`, `.` and `~`.
fn words(a: Allocator, name: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var it = std.mem.tokenizeAny(u8, name, words_sep);
    while (it.next()) |w| try out.append(a, w);
    return out.items;
}

fn upperCamel(a: Allocator, o: *std.ArrayList(u8), name: []const u8) !void {
    for (try words(a, name)) |w| {
        try o.append(a, std.ascii.toUpper(w[0]));
        try o.appendSlice(a, w[1..]);
    }
}

fn snake(a: Allocator, o: *std.ArrayList(u8), name: []const u8) !void {
    for (try words(a, name)) |w| {
        if (o.items.len > 0) try o.append(a, '_');
        for (w, 0..) |c, k| {
            if (k > 0 and std.ascii.isUpper(c) and !std.ascii.isUpper(w[k - 1])) try o.append(a, '_');
            try o.append(a, std.ascii.toLower(c));
        }
    }
}

/// Roc's reserved words, and the header words, which name no field or variable.
const roc_words = [_][]const u8{ "app", "module", "package", "platform", "exposing", "requires", "provides", "imports", "with", "hosted", "interface", "generates" };

fn isRocWord(name: []const u8) bool {
    if (lex.isKeyword(name)) return true;
    for (roc_words) |w| if (std.mem.eql(u8, w, name)) return true;
    return false;
}

fn isLowerName(name: []const u8) bool {
    if (name.len == 0 or !std.ascii.isLower(name[0])) return false;
    for (name) |c| if (!(std.ascii.isLower(c) or std.ascii.isDigit(c) or c == '_')) return false;
    return true;
}

const int_types = [_][]const u8{ "U8", "U16", "U32", "U64", "I8", "I16", "I32", "I64" };

fn isInt(ty: []const u8) bool {
    for (int_types) |t| if (std.mem.eql(u8, t, ty)) return true;
    return false;
}

/// A static segment: letters, digits and `-._~` (no percent-encoding needed).
fn isStaticText(name: []const u8) bool {
    if (name.len == 0) return false;
    for (name) |c| if (!(std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, words_sep, c) != null)) return false;
    return true;
}

/// The segment of a directory name, or why it is not one (title and sentence).
fn segOf(s: *Scan, name: []const u8) !union(enum) { ok: Seg, bad: struct { title: []const u8, why: []const u8 } } {
    const a = s.a;
    if (name.len >= 2 and name[0] == '(' and name[name.len - 1] == ')') {
        const g = name[1 .. name.len - 1];
        if (!isStaticText(g) or !std.ascii.isAlphabetic(g[0])) return .{ .bad = .{ .title = "ROUTE NAME", .why = try std.fmt.allocPrint(a, "The group `{s}` is not a name: a group is `(name)`, letters, digits, `-` and `_`, starting with a letter.", .{name}) } };
        return .{ .ok = .{ .kind = .group, .name = g } };
    }
    if (name.len > 0 and name[0] == '[') {
        var kind: Kind = .param;
        var body: []const u8 = undefined;
        if (std.mem.startsWith(u8, name, "[[") and std.mem.endsWith(u8, name, "]]") and name.len > 4) {
            kind = .optional;
            body = name[2 .. name.len - 2];
        } else if (std.mem.startsWith(u8, name, "[...") and std.mem.endsWith(u8, name, "]") and name.len > 5) {
            kind = .rest;
            body = name[4 .. name.len - 1];
        } else if (name[name.len - 1] == ']' and name.len > 2) {
            body = name[1 .. name.len - 1];
        } else return .{ .bad = .{ .title = "ROUTE PARAM", .why = try std.fmt.allocPrint(a, "`{s}` is not a segment: a parameter is `[name]` or `[name=Type]`, an optional one `[[name]]`, the rest of the path `[...name]`.", .{name}) } };
        const eq = std.mem.indexOfScalar(u8, body, '=');
        const pname = if (eq) |k| body[0..k] else body;
        const ty = if (eq) |k| body[k + 1 ..] else "";
        if (!isLowerName(pname) or isRocWord(pname))
            return .{ .bad = .{ .title = "ROUTE PARAM", .why = try std.fmt.allocPrint(a, "The parameter `{s}` of `{s}` is not a Roc field name: lower case letters, digits and `_`, starting with a letter, and not a Roc keyword.", .{ pname, name }) } };
        if (kind == .rest and ty.len > 0)
            return .{ .bad = .{ .title = "ROUTE PARAM", .why = try std.fmt.allocPrint(a, "The rest of the path `{s}` is a `List(Str)` of its segments, with no type: write `[...{s}]`.", .{ name, pname }) } };
        const t: []const u8 = if (std.mem.eql(u8, ty, "Str")) "" else ty;
        if (t.len > 0 and !isInt(t)) {
            const known = for (s.opts.modules) |m| {
                if (std.mem.eql(u8, m, t)) break true;
            } else false;
            if (!known) return .{ .bad = .{ .title = "ROUTE PARAM", .why = try std.fmt.allocPrint(a, "The type `{s}` of the parameter `{s}` is not `Str`, an integer type (`U8` to `U64`, `I8` to `I64`) or a type module of the app (`{s}.roc` next to `app.roc`, with `from_str : Str -> Try({s}, _)` and `to_str : {s} -> Str`).", .{ t, pname, t, t, t }) } };
        }
        return .{ .ok = .{ .kind = kind, .name = pname, .ty = t } };
    }
    if (!isStaticText(name)) return .{ .bad = .{ .title = "ROUTE NAME", .why = try std.fmt.allocPrint(a, "The directory `{s}` is not a URL segment: a static segment has letters, digits and `-._~` (a parameter is `[name]`, a group `(name)`).", .{name}) } };
    if (std.mem.eql(u8, name, "_boink")) return .{ .bad = .{ .title = "ROUTE NAME", .why = "The segment `_boink` is the directory of boink's own files in a site: rename the directory." } };
    return .{ .ok = .{ .kind = .static, .name = name } };
}

fn paramType(a: Allocator, p: Param) ![]const u8 {
    const t: []const u8 = if (p.ty.len == 0) "Str" else p.ty;
    return switch (p.kind) {
        .optional => std.fmt.allocPrint(a, "Try({s}, [Missing])", .{t}),
        .rest => "List(Str)",
        else => t,
    };
}

/// `{ id : U64, lang : Try(Str, [Missing]) }`, or "" for none.
fn paramsType(a: Allocator, ps: []const Param) ![]const u8 {
    if (ps.len == 0) return "";
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, "{ ");
    for (ps, 0..) |p, k| {
        if (k > 0) try o.appendSlice(a, ", ");
        try o.print(a, "{s} : {s}", .{ p.name, try paramType(a, p) });
    }
    try o.appendSlice(a, " }");
    return o.items;
}

fn appTypes(a: Allocator, ps: []const Param, out: *std.ArrayList([]const u8)) !void {
    for (ps) |p| if (p.ty.len > 0 and !isInt(p.ty)) {
        for (out.items) |x| {
            if (std.mem.eql(u8, x, p.ty)) break;
        } else try out.append(a, p.ty);
    };
}

fn infoOf(a: Allocator, src: []const u8) !Info {
    var d: diagm.Diag = .{ .gpa = a, .file = "", .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = &d };
    const file = ps.parseFile() catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Reported => return .{},
    };
    var info: Info = .{};
    for (file.scripts) |sc| {
        const si = try parse.scanScript(a, src, sc.body);
        if (!sc.module) {
            for (si.aliases) |al| if (std.mem.eql(u8, al.name, "Model")) {
                info.fields = (try parse.recordFields(a, al.body)) orelse &.{};
            };
        } else for (si.names) |n| {
            if (std.mem.eql(u8, n.text(src), "guard")) info.guard = true;
            if (std.mem.eql(u8, n.text(src), "screen")) info.screen = true;
            if (std.mem.eql(u8, n.text(src), "tabs")) info.tabs = true;
        }
    }
    return info;
}

/// The URL pattern of a page as the user wrote it (`/posts/[id=U64]`), for messages.
fn patternText(a: Allocator, segs: []const Seg) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    for (segs) |sg| switch (sg.kind) {
        .group => {},
        .static => try o.print(a, "/{s}", .{sg.name}),
        .param => try o.print(a, "/[{s}{s}{s}]", .{ sg.name, if (sg.ty.len > 0) "=" else "", sg.ty }),
        .optional => try o.print(a, "/[[{s}{s}{s}]]", .{ sg.name, if (sg.ty.len > 0) "=" else "", sg.ty }),
        .rest => try o.print(a, "/[...{s}]", .{sg.name}),
    };
    if (o.items.len == 0) try o.append(a, '/');
    return o.items;
}

pub fn scan(a: Allocator, entries: []const Entry, opts: Options) !Tree {
    var s: Scan = .{ .a = a, .opts = opts, .entries = entries };
    _ = try s.nodeOf(dir_name, null);
    // The files and directories.
    const Found = struct { entry: Entry, node: usize, role: Role, rank: ?usize };
    var found: std.ArrayList(Found) = .empty;
    for (entries) |e| {
        if (!std.mem.startsWith(u8, e.rel, dir_name ++ "/")) continue;
        var parent: usize = 0;
        var it = std.mem.splitScalar(u8, e.rel[dir_name.len + 1 ..], '/');
        var at: usize = dir_name.len;
        var last: []const u8 = "";
        while (it.next()) |part| {
            if (it.index == null) {
                last = part;
                break;
            }
            at += 1 + part.len;
            parent = try s.nodeOf(e.rel[0..at], parent);
        }
        if (roleName(last)) |n| {
            try found.append(a, .{ .entry = e, .node = parent, .role = n.role, .rank = rankOf(n.variant, opts.schema) });
        } else if ((std.mem.startsWith(u8, last, "Page.") or std.mem.startsWith(u8, last, "Layout.")) and std.mem.endsWith(u8, last, ".boink")) {
            try s.err(e.rel, e.text, "ROUTE FILE", "`{s}` is not a route file: a file for one target is `Page.<name>.boink` or `Layout.<name>.boink` with the name `web`, `mobile`, `android` or `ios`.", .{last});
        } else {
            try s.err(e.rel, e.text, "ROUTE FILE", "`{s}` is not a route file: `{s}/` holds `Page.boink` (a URL) and `Layout.boink` (what wraps the pages below it) only. Put components and other modules next to `app.roc`.", .{ last, dir_name });
        }
    }
    // Of each directory and role, the file that the target takes (NV9).
    for (found.items) |c| {
        const rank = c.rank orelse continue;
        const beaten = for (found.items) |d| {
            if (d.node == c.node and d.role == c.role and d.rank != null and d.rank.? < rank) break true;
        } else false;
        if (beaten) continue;
        try s.files.append(a, .{ .rel = c.entry.rel, .src = c.entry.text, .node = c.node, .role = c.role, .info = try infoOf(a, c.entry.text) });
        const f = s.files.items.len - 1;
        switch (c.role) {
            .page => s.nodes.items[c.node].page = f,
            .layout => s.nodes.items[c.node].layout = f,
        }
    }
    // A URL is one for all targets: a directory with a page needs one for this target too.
    for (found.items, 0..) |c, k| {
        if (c.role != .page or s.nodes.items[c.node].page != null) continue;
        const said = for (found.items[0..k]) |d| {
            if (d.node == c.node and d.role == .page) break true;
        } else false;
        if (said) continue;
        var own: std.ArrayList(u8) = .empty;
        for (variantsOf(opts.schema)) |v| try own.print(a, " or `Page.{s}.boink`", .{v});
        try s.err(c.entry.rel, c.entry.text, "ROUTE VARIANT", "`{s}/` has a page for other targets, but none for `{s}`: add `Page.boink` (the page of each target with no file of its own){s}.", .{ s.nodes.items[c.node].rel, targetName(opts.schema), own.items });
    }
    // The segments.
    for (s.nodes.items, 0..) |*n0, k| {
        _ = n0;
        if (k == 0) continue;
        const n = &s.nodes.items[k];
        if (n.bad) continue;
        switch (try segOf(&s, n.name)) {
            .ok => |sg| n.seg = sg,
            .bad => |b| {
                if (s.firstFile(k)) |f| try s.fileErr(f, b.title, "{s}", .{b.why});
                s.markBad(k);
            },
        }
    }
    // Parameters and names, root down (a node's parent comes before it).
    for (s.nodes.items, 0..) |_, k| {
        const n = &s.nodes.items[k];
        if (n.bad) continue;
        var segs: std.ArrayList(Seg) = .empty;
        var params: std.ArrayList(Param) = .empty;
        if (n.parent) |p| {
            try segs.appendSlice(a, s.nodes.items[p].segs);
            try params.appendSlice(a, s.nodes.items[p].params);
        }
        if (n.seg) |sg| {
            if (s.nodes.items[n.parent.?].segs.len > 0) {
                const prev = s.nodes.items[n.parent.?].segs;
                for (prev) |q| if (q.kind == .rest) {
                    if (s.firstFile(k)) |f| try s.fileErr(f, "ROUTE PARAM", "`[...{s}]` takes the rest of the path, so it is the last segment of its branch: `{s}` cannot be below it.", .{ q.name, n.name });
                    s.markBad(k);
                    break;
                };
                if (n.bad) continue;
            }
            try segs.append(a, sg);
            if (sg.kind == .param or sg.kind == .optional or sg.kind == .rest) {
                for (params.items) |q| if (std.mem.eql(u8, q.name, sg.name)) {
                    if (s.firstFile(k)) |f| try s.fileErr(f, "ROUTE PARAM", "Two segments of this path are the parameter `{s}`: rename one.", .{sg.name});
                    s.markBad(k);
                    break;
                };
                if (n.bad) continue;
                try params.append(a, .{ .name = sg.name, .kind = sg.kind, .ty = sg.ty });
            }
        }
        n.segs = segs.items;
        n.params = params.items;
    }
    // Module names.
    for (s.files.items, 0..) |*f, k| {
        const n = s.nodes.items[f.node];
        if (n.bad) continue;
        var o: std.ArrayList(u8) = .empty;
        try o.appendSlice(a, routes_module);
        for (n.segs) |sg| try upperCamel(a, &o, sg.name);
        try o.appendSlice(a, if (f.role == .page) "Page" else "Layout");
        f.module = o.items;
        for (s.files.items[0..k]) |g| if (std.mem.eql(u8, g.module, f.module)) {
            try s.fileErr(k, "ROUTE NAME", "This file and `{s}` both make the module `{s}`: rename one of their directories.", .{ g.rel, f.module });
            f.module = "";
            break;
        };
    }
    // Layouts: state names, keys and tree tags.
    for (s.nodes.items, 0..) |*n, k| {
        const lf = n.layout orelse continue;
        if (n.bad or s.files.items[lf].module.len == 0) continue;
        if (k == 0) {
            n.state = "root";
            n.key = "root";
            continue;
        }
        var st: std.ArrayList(u8) = .empty;
        try snake(a, &st, n.seg.?.name);
        var key: std.ArrayList(u8) = .empty;
        var tag: std.ArrayList(u8) = .empty;
        for (n.segs) |sg| {
            try snake(a, &key, sg.name);
            try upperCamel(a, &tag, sg.name);
        }
        try tag.appendSlice(a, "Tree");
        n.state = st.items;
        n.key = key.items;
        n.tree_tag = tag.items;
        if (isRocWord(n.state) or !isLowerName(n.state)) {
            try s.fileErr(lf, "ROUTE NAME", "This layout's state is named by its directory, `{s}`, which {s}: rename the directory (for example `{s}_page`).", .{ n.state, if (isRocWord(n.state)) "is a Roc keyword" else "is not a Roc field name", n.state });
            n.state = "";
        } else if (std.mem.eql(u8, n.key, "root")) {
            try s.fileErr(lf, "ROUTE NAME", "This layout's state would be `root`, the name of the root layout's state (`{s}/Layout.boink`): rename the directory.", .{dir_name});
            n.state = "";
        }
    }
    // Pages: tags, parameters, layouts above.
    var pages: std.ArrayList(PageX) = .empty;
    for (s.files.items, 0..) |f, k| {
        if (f.role != .page or f.module.len == 0) continue;
        const n = s.nodes.items[f.node];
        if (n.bad) continue;
        var tag: std.ArrayList(u8) = .empty;
        for (n.segs) |sg| if (sg.kind != .group) try upperCamel(a, &tag, sg.name);
        if (tag.items.len == 0) try tag.appendSlice(a, "Index");
        if (!std.ascii.isUpper(tag.items[0])) {
            try s.fileErr(k, "ROUTE NAME", "This page's route tag would be `{s}`, which is not a Roc tag: a tag starts with a letter. Rename the first static directory of its path.", .{tag.items});
            continue;
        }
        var chain: std.ArrayList(usize) = .empty;
        var at: ?usize = f.node;
        while (at) |x| : (at = s.nodes.items[x].parent) if (s.nodes.items[x].layout != null) try chain.insert(a, 0, x);
        try pages.append(a, .{ .file = k, .tag = tag.items, .params = n.params, .chain = chain.items });
    }
    // Tag names: one per page, and none that a tree of the same union or `NotFound` has.
    for (pages.items, 0..) |p, k| {
        for (pages.items[0..k]) |q| if (std.mem.eql(u8, p.tag, q.tag)) {
            try s.fileErr(p.file, "ROUTE NAME", "This page and `{s}` both make the route tag `{s}` (a tag joins the static segments and parameter names of the path): rename a directory of one.", .{ s.files.items[q.file].rel, p.tag });
            break;
        };
        for (s.nodes.items) |n| if (n.tree_tag.len > 0 and std.mem.eql(u8, n.tree_tag, p.tag)) {
            try s.fileErr(p.file, "ROUTE NAME", "This page's route tag `{s}` is the tag of the layout `{s}` in the router's page union: rename a directory.", .{ p.tag, s.files.items[n.layout.?].rel });
        };
    }
    // Layout states: unique keys.
    for (s.nodes.items, 0..) |n, k| {
        if (n.key.len == 0) continue;
        for (s.nodes.items[0..k]) |m| if (std.mem.eql(u8, m.key, n.key)) {
            try s.fileErr(n.layout.?, "ROUTE NAME", "This layout and `{s}` both keep their state as `{s}` in the router's `Layouts`: rename a directory.", .{ s.files.items[m.layout.?].rel, n.key });
        };
    }
    if (s.errors > 0) return s.done(&.{}, "", "");
    // The variants of each page: one per choice of its optional segments.
    var variants: std.ArrayList(Variant) = .empty;
    for (pages.items, 0..) |*p, pi| {
        const segs = s.nodes.items[s.files.items[p.file].node].segs;
        var opts_n: usize = 0;
        for (segs) |sg| if (sg.kind == .optional) {
            opts_n += 1;
        };
        if (opts_n > 6) {
            try s.fileErr(p.file, "ROUTE PARAM", "This path has {d} optional segments: at most 6.", .{opts_n});
            continue;
        }
        var mask: usize = 0;
        while (mask < (@as(usize, 1) << @intCast(opts_n))) : (mask += 1) {
            var items: std.ArrayList(Item) = .empty;
            var oi: usize = 0;
            var pk: usize = 0;
            for (segs) |sg| switch (sg.kind) {
                .group => {},
                .static => try items.append(a, .{ .cls = .static, .text = sg.name }),
                .param => {
                    try items.append(a, if (sg.ty.len == 0) .{ .cls = .str, .param = pk } else .{ .cls = .typed, .text = sg.ty, .param = pk });
                    pk += 1;
                },
                .optional => {
                    // Bit set: the segment is absent.
                    if (mask & (@as(usize, 1) << @intCast(oi)) == 0)
                        try items.append(a, if (sg.ty.len == 0) .{ .cls = .str, .param = pk, .opt = true } else .{ .cls = .typed, .text = sg.ty, .param = pk, .opt = true });
                    oi += 1;
                    pk += 1;
                },
                .rest => {
                    try items.append(a, .{ .cls = .rest, .param = pk });
                    pk += 1;
                },
            };
            const v: Variant = .{ .page = pi, .items = items.items };
            try p.variants.append(a, v);
            try variants.append(a, v);
        }
    }
    // Two pages (or two variants of one) that match the same URLs.
    for (variants.items, 0..) |v, k| for (variants.items[0..k]) |w| {
        if (v.items.len != w.items.len) continue;
        const same = for (v.items, w.items) |x, y| {
            if (!x.sameClass(y)) break false;
        } else true;
        if (!same) continue;
        const pv = pages.items[v.page];
        const pw = pages.items[w.page];
        const pat = try patternText(a, s.nodes.items[s.files.items[pw.file].node].segs);
        if (v.page == w.page) {
            try s.fileErr(pv.file, "ROUTE CLASH", "Two choices of the optional segments of this page (`{s}`) match the same URLs: a URL with one of them cannot say which. Make one of them a required or a static segment.", .{pat});
        } else {
            try s.fileErr(pv.file, "ROUTE CLASH", "This page and `{s}` (`{s}`) match the same URLs: rename a static segment, or give a parameter a type.", .{ s.files.items[pw.file].rel, pat });
        }
        break;
    };
    if (s.errors > 0) return s.done(&.{}, "", "");
    std.mem.sort(Variant, variants.items, {}, variantLess);
    // The pages in priority order (each by its first variant): the order of `Route`'s tags
    // and of every list made from the pages.
    {
        var new_of = try a.alloc(?usize, pages.items.len);
        @memset(new_of, null);
        var ordered: std.ArrayList(PageX) = .empty;
        for (variants.items) |v| if (new_of[v.page] == null) {
            new_of[v.page] = ordered.items.len;
            try ordered.append(a, pages.items[v.page]);
        };
        for (variants.items) |*v| v.page = new_of[v.page].?;
        for (ordered.items) |*p| for (p.variants.items) |*v| {
            v.page = new_of[v.page].?;
        };
        pages = ordered;
    }
    // A page that every URL it could match reaches first through others never matches.
    var cover: Cover = .{};
    var catch_all = false;
    for (variants.items) |v| {
        if (cover.full()) {
            const p = pages.items[v.page];
            try s.fileErr(p.file, "ROUTE CLASH", "This page never matches: the pages before it in priority (static segments first, then typed, `Str`, optional and rest segments) match every URL already.", .{});
            continue;
        }
        cover.add(v.items, false);
    }
    catch_all = cover.full();
    if (s.errors > 0) return s.done(&.{}, "", "");
    if (!catch_all) {
        const at: ?usize = if (s.nodes.items[0].layout) |f| f else if (s.nodes.items[0].page) |f| f else if (s.files.items.len > 0) 0 else null;
        if (at) |f| {
            try s.msgs.append(a, .{ .rel = s.files.items[f].rel, .src = s.files.items[f].src, .kind = .warning, .title = "ROUTE FALLBACK", .body = try std.fmt.allocPrint(a, "No page matches every URL, so a URL that no page matches is `Route.NotFound` and shows the root layout with no page in it. Add a not-found page: `{s}/[...path]/Page.boink`.", .{dir_name}) });
        }
    }
    var g: Gen = .{ .s = &s, .pages = pages.items, .variants = variants.items, .not_found = !catch_all };
    const route_roc = try g.routeRoc();
    const routes_boink = try g.routesBoink();
    // The route files and their names (gen `Route`).
    var files: std.ArrayList(File) = .empty;
    var types: std.ArrayList([]const u8) = .empty;
    for (s.files.items) |f| {
        const n = s.nodes.items[f.node];
        var layouts: std.ArrayList(gen.Route.Layout) = .empty;
        var at: ?usize = if (f.role == .page) f.node else n.parent;
        while (at) |x| : (at = s.nodes.items[x].parent) {
            const m = s.nodes.items[x];
            if (m.layout) |lf| if (s.files.items[lf].info.fields != null) try layouts.insert(a, 0, .{ .name = m.state, .module = s.files.items[lf].module });
        }
        types.clearRetainingCapacity();
        try appTypes(a, n.params, &types);
        try files.append(a, .{ .rel = f.rel, .src = f.src, .module = f.module, .route = .{
            .role = f.role,
            .params = try paramsType(a, n.params),
            .layouts = layouts.items,
            .types = try a.dupe([]const u8, types.items),
        } });
    }
    var tree = s.done(files.items, route_roc, routes_boink);
    tree.statics = try staticPaths(a, variants.items);
    tree.dynamics = try dynamicPatterns(a, &s, pages.items, variants.items);
    return tree;
}

/// The paths of the variants that are static segments only, or static segments and a rest
/// at the end (the path without it), each once, `/` left out.
fn staticPaths(a: Allocator, variants: []const Variant) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (variants) |v| {
        var o: std.ArrayList(u8) = .empty;
        const ok = for (v.items, 0..) |it, k| switch (it.cls) {
            .static => try o.print(a, "/{s}", .{it.text}),
            .rest => if (k + 1 != v.items.len) break false,
            else => break false,
        } else true;
        if (!ok or o.items.len == 0) continue;
        const dup = for (out.items) |p| {
            if (std.mem.eql(u8, p, o.items)) break true;
        } else false;
        if (!dup) try out.append(a, o.items);
    }
    std.mem.sort([]const u8, out.items, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lt);
    return out.items;
}

/// The routes with a parameter or a rest, for the host configs: one pattern per variant that
/// is not static, with the page's route as the user wrote it (`posts/[...rest]`). A rest at
/// the start of the path (the not-found page) has none.
fn dynamicPatterns(a: Allocator, s: *const Scan, pages: []const PageX, variants: []const Variant) ![]const hostsm.Pattern {
    var out: std.ArrayList(hostsm.Pattern) = .empty;
    for (variants) |v| {
        var segs: std.ArrayList(hostsm.Seg) = .empty;
        var dynamic = false;
        for (v.items) |it| switch (it.cls) {
            .static => try segs.append(a, .{ .kind = .static, .text = it.text }),
            .str, .typed => {
                dynamic = true;
                try segs.append(a, .{ .kind = .param, .text = pages[v.page].params[it.param].name });
            },
            .rest => {
                dynamic = true;
                try segs.append(a, .{ .kind = .rest, .text = pages[v.page].params[it.param].name });
            },
        };
        if (!dynamic or (segs.items.len == 1 and segs.items[0].kind == .rest)) continue;
        const pat = try patternText(a, s.nodes.items[s.files.items[pages[v.page].file].node].segs);
        try out.append(a, .{ .segs = segs.items, .label = if (pat.len > 0) pat[1..] else pat });
    }
    return out.items;
}

fn variantLess(_: void, x: Variant, y: Variant) bool {
    const n = @max(x.items.len, y.items.len);
    var k: usize = 0;
    while (k < n) : (k += 1) {
        if (k >= x.items.len) return true; // the shorter first (an end before a rest)
        if (k >= y.items.len) return false;
        const a = x.items[k];
        const b = y.items[k];
        if (a.rank() != b.rank()) return a.rank() < b.rank();
        const o = std.mem.order(u8, a.text, b.text);
        if (o != .eq) return o == .lt;
    }
    return x.page < y.page;
}

/// Which lengths of segment lists the patterns so far match whatever the segments: a list of
/// `Str` patterns of length n matches all lists of n segments; with a rest after k of them,
/// all lists of k or more. Static and typed segments match only some lists.
const Cover = struct {
    lens: u64 = 0,
    from: ?usize = null,

    fn add(c: *Cover, items: []const Item, typed_as_str: bool) void {
        var k: usize = 0;
        for (items) |it| switch (it.cls) {
            .str => k += 1,
            .typed => if (typed_as_str) {
                k += 1;
            } else return,
            .static => return,
            .rest => {
                if (c.from == null or k < c.from.?) c.from = k;
                return;
            },
        };
        if (k < 64) c.lens |= @as(u64, 1) << @intCast(k);
    }

    fn full(c: Cover) bool {
        const f = c.from orelse return false;
        var n: usize = 0;
        while (n < f) : (n += 1) if (n >= 64 or c.lens & (@as(u64, 1) << @intCast(n)) == 0) return false;
        return true;
    }
};

/// The functions of the stack form (NV4) after `verdict_of`: the top entry, the guard effect on
/// it, and the stack after each event of `boink.nav`.
const stack_fns = "\n" ++
    "# The top entry: the page that shows.\n" ++
    "top : Model -> Entry\n" ++
    "top = |m| m.stack.last() ?? { id: 0, nav: m.nav, route: m.route, page: page_of(m.route) }\n" ++
    "\n" ++
    stack_shared ++
    stack_moves;

/// The functions of the stack form and of the tabs form: the guard effect on the top entry, and a covered entry.
const stack_shared =
    "# The page of an entry shows when its guards, root layout down, let it.\n" ++
    "is_shown : Entry, Layouts -> Bool\n" ++
    "is_shown = |e, layouts|\n" ++
    "\tmatch verdict_of({ page: e.page, layouts }) {\n" ++
    "\t\tShow => Bool.True\n" ++
    "\t\tRedirect(_) => Bool.False\n" ++
    "\t}\n" ++
    "\n" ++
    "# The key of the guard effect: \"\" while the top page shows, else where it sends the app.\n" ++
    "verdict_key : Model -> Str\n" ++
    "verdict_key = |m|\n" ++
    "\tmatch verdict_of({ page: top(m).page, layouts: m.layouts }) {\n" ++
    "\t\tShow => \"\"\n" ++
    "\t\tRedirect(r) => Route.href(r)\n" ++
    "\t}\n" ++
    "\n" ++
    "enforce! : Model, Ctx(Model) => {}\n" ++
    "enforce! = |m, ctx|\n" ++
    "\tmatch verdict_of({ page: top(m).page, layouts: m.layouts }) {\n" ++
    "\t\tRedirect(r) => Router.replace!(ctx, Route.href(r))\n" ++
    "\t\tShow => {}\n" ++
    "\t}\n" ++
    "\n" ++
    "# A covered entry asks nothing: a held navigation is the question of the top entry.\n" ++
    "covered : Entry -> Entry\n" ++
    "covered = |e|\n" ++
    "\tmatch e.nav.held {\n" ++
    "\t\tNone => e\n" ++
    "\t\tHeld(_) => { ..e, nav: { ..e.nav, held: None } }\n" ++
    "\t}\n";

/// The stack form after each event of `boink.nav`.
const stack_moves =
    "\n" ++
    "# The stack after a move to the entry `nav.at` of route `r`: the entries below it stay, the entries\n" ++
    "# above it go. The entry keeps its page when its route is `r` (a pop, a change of the query), else it\n" ++
    "# is a new entry with a new `id` (a push, a replace with another route).\n" ++
    "moved : Model, Router.Nav, Route -> { stack : List(Entry), made : U64 }\n" ++
    "moved = |m, nav, r| {\n" ++
    "\tbelow = m.stack.sublist({ start: 0, len: nav.at }).map(covered)\n" ++
    "\tmatch m.stack.get(nav.at) {\n" ++
    "\t\tOk(e) if e.route == r => { stack: below.append({ ..e, nav }), made: m.made }\n" ++
    "\t\t_ => { stack: below.append({ id: m.made, nav, route: r, page: page_of(r) }), made: m.made + 1 }\n" ++
    "\t}\n" ++
    "}\n" ++
    "\n" ++
    "# The stack with `nav` in the top entry: a held navigation, or its end.\n" ++
    "on_top : Model, Router.Nav -> List(Entry)\n" ++
    "on_top = |m, nav| m.stack.drop_last(1).append({ ..top(m), nav })\n" ++
    "\n" ++
    "# A navigation the host reports on `boink.nav`: the new `nav`, its route and the stack.\n" ++
    "next : Model, Str -> { nav : Router.Nav, route : Route, stack : List(Entry), made : U64 }\n" ++
    "next = |m, e|\n" ++
    "\tmatch Router.event(e) {\n" ++
    "\t\tOk(Nav(ev)) => {\n" ++
    "\t\t\tnav = Router.apply(m.nav, ev)\n" ++
    "\t\t\tr = Route.parse(nav.url)\n" ++
    "\t\t\ts = moved(m, nav, r)\n" ++
    "\t\t\t{ nav, route: r, stack: s.stack, made: s.made }\n" ++
    "\t\t}\n" ++
    "\t\tOk(Held(ev)) => {\n" ++
    "\t\t\tnav = { ..m.nav, held: Held(ev) }\n" ++
    "\t\t\t{ nav, route: m.route, stack: on_top(m, nav), made: m.made }\n" ++
    "\t\t}\n" ++
    "\t\tOk(Stay) => {\n" ++
    "\t\t\tnav = { ..m.nav, held: None }\n" ++
    "\t\t\t{ nav, route: m.route, stack: on_top(m, nav), made: m.made }\n" ++
    "\t\t}\n" ++
    "\t\tErr(BadEvent) => { nav: m.nav, route: m.route, stack: m.stack, made: m.made }\n" ++
    "\t}\n" ++
    "\n" ++
    "# A link from outside (`link` on `boink.nav`): the stack becomes the page of its URL, with the pages\n" ++
    "# above it below.\n" ++
    "linked! : Str, Ctx(Model) => {}\n" ++
    "linked! = |e, ctx|\n" ++
    "\tmatch Router.link(e) {\n" ++
    "\t\tOk(url) => Router.reset!(ctx, parents(Route.parse(url)).map(Route.href).append(url))\n" ++
    "\t\tErr(NotLink) => {}\n" ++
    "\t}\n" ++
    "\n" ++
    "# The exit of a screen: the native container plays it and tells its end.\n" ++
    "screen_exit : {} -> MobileAnim\n" ++
    "screen_exit = |_| MobileAnim.screen({})\n";


/// The functions of the tabs form (NV11, docs/MOBILE_NAVIGATION_DESIGN.md 4.3) after `verdict_of`: each tab has
/// its own stack; the events of `boink.nav` move the stack of the active tab, and `tab` selects a tab.
const tabs_fns = "\n" ++
    "# The stack of the active tab.\n" ++
    "stack_of : Model -> List(Entry)\n" ++
    "stack_of = |m|\n" ++
    "\tmatch m.tabs.get(m.tab) {\n" ++
    "\t\tOk(t) => t.stack\n" ++
    "\t\tErr(_) => []\n" ++
    "\t}\n" ++
    "\n" ++
    "# The tabs with `s` as the stack of the active one.\n" ++
    "with_stack : Model, List(Entry) -> List(TabStack)\n" ++
    "with_stack = |m, s| m.tabs.map(|t| if (t.n == m.tab) { ..t, stack: s } else t)\n" ++
    "\n" ++
    "# The top entry of the active tab: the page that shows.\n" ++
    "top : Model -> Entry\n" ++
    "top = |m| stack_of(m).last() ?? { id: 0, nav: m.nav, route: m.route, page: page_of(m.route) }\n" ++
    "\n" ++
    stack_shared ++
    "\n" ++
    "# The stack of the active tab after a move to the entry `nav.at` of route `r`: the entries below it stay, the\n" ++
    "# entries above it go. The entry keeps its page when its route is `r`, else it is a new entry with a new `id`.\n" ++
    "moved : Model, Router.Nav, Route -> { tabs : List(TabStack), made : U64 }\n" ++
    "moved = |m, nav, r| {\n" ++
    "\ts = stack_of(m)\n" ++
    "\tbelow = s.sublist({ start: 0, len: nav.at }).map(covered)\n" ++
    "\tmatch s.get(nav.at) {\n" ++
    "\t\tOk(e) if e.route == r => { tabs: with_stack(m, below.append({ ..e, nav })), made: m.made }\n" ++
    "\t\t_ => { tabs: with_stack(m, below.append({ id: m.made, nav, route: r, page: page_of(r) })), made: m.made + 1 }\n" ++
    "\t}\n" ++
    "}\n" ++
    "\n" ++
    "# The tabs with `nav` in the top entry of the active tab: a held navigation, or its end.\n" ++
    "on_top : Model, Router.Nav -> List(TabStack)\n" ++
    "on_top = |m, nav| with_stack(m, stack_of(m).drop_last(1).append({ ..top(m), nav }))\n" ++
    "\n" ++
    "# The text `tab\\nK\\nINDEX\\nURL` of the host: tab `k` is active, at the entry `at` of URL `url`.\n" ++
    "tab_event : Str -> Try({ k : U64, at : U64, url : Str }, [NotTab])\n" ++
    "tab_event = |e|\n" ++
    "\tmatch e.split_on(\"\\n\") {\n" ++
    "\t\t[\"tab\", k, i, .. as rest] =>\n" ++
    "\t\t\tmatch (U64.from_str(k), U64.from_str(i)) {\n" ++
    "\t\t\t\t(Ok(kn), Ok(at)) => Ok({ k: kn, at, url: Str.join_with(rest, \"\\n\") })\n" ++
    "\t\t\t\t_ => Err(NotTab)\n" ++
    "\t\t\t}\n" ++
    "\t\t_ => Err(NotTab)\n" ++
    "\t}\n" ++
    "\n" ++
    "# Tab `k` is active: its top entry shows, and at its first selection it gets its first entry. The tab that it\n" ++
    "# leaves asks nothing (the host ended its held navigation).\n" ++
    "selected : Model, U64, U64, Str -> { nav : Router.Nav, route : Route, tab : U64, tabs : List(TabStack), made : U64 }\n" ++
    "selected = |m, k, at, url| {\n" ++
    "\tleft = with_stack(m, stack_of(m).map(covered))\n" ++
    "\tmatch left.get(k) {\n" ++
    "\t\tOk(t) =>\n" ++
    "\t\t\tmatch t.stack.last() {\n" ++
    "\t\t\t\tOk(e) => { nav: e.nav, route: e.route, tab: k, tabs: left, made: m.made }\n" ++
    "\t\t\t\tErr(_) => {\n" ++
    "\t\t\t\t\tnav = Router.start(url, at)\n" ++
    "\t\t\t\t\tr = Route.parse(url)\n" ++
    "\t\t\t\t\tfirst = { id: m.made, nav, route: r, page: page_of(r) }\n" ++
    "\t\t\t\t\t{ nav, route: r, tab: k, tabs: left.set(k, { ..t, stack: [first] }) ?? left, made: m.made + 1 }\n" ++
    "\t\t\t\t}\n" ++
    "\t\t\t}\n" ++
    "\t\tErr(_) => { nav: m.nav, route: m.route, tab: m.tab, tabs: m.tabs, made: m.made }\n" ++
    "\t}\n" ++
    "}\n" ++
    "\n" ++
    "# A navigation the host reports on `boink.nav`: the new `nav`, its route, the active tab and the tabs.\n" ++
    "next : Model, Str -> { nav : Router.Nav, route : Route, tab : U64, tabs : List(TabStack), made : U64 }\n" ++
    "next = |m, e|\n" ++
    "\tmatch tab_event(e) {\n" ++
    "\t\tOk(t) => selected(m, t.k, t.at, t.url)\n" ++
    "\t\tErr(NotTab) =>\n" ++
    "\t\t\tmatch Router.event(e) {\n" ++
    "\t\t\t\tOk(Nav(ev)) => {\n" ++
    "\t\t\t\t\tnav = Router.apply(m.nav, ev)\n" ++
    "\t\t\t\t\tr = Route.parse(nav.url)\n" ++
    "\t\t\t\t\ts = moved(m, nav, r)\n" ++
    "\t\t\t\t\t{ nav, route: r, tab: m.tab, tabs: s.tabs, made: s.made }\n" ++
    "\t\t\t\t}\n" ++
    "\t\t\t\tOk(Held(ev)) => {\n" ++
    "\t\t\t\t\tnav = { ..m.nav, held: Held(ev) }\n" ++
    "\t\t\t\t\t{ nav, route: m.route, tab: m.tab, tabs: on_top(m, nav), made: m.made }\n" ++
    "\t\t\t\t}\n" ++
    "\t\t\t\tOk(Stay) => {\n" ++
    "\t\t\t\t\tnav = { ..m.nav, held: None }\n" ++
    "\t\t\t\t\t{ nav, route: m.route, tab: m.tab, tabs: on_top(m, nav), made: m.made }\n" ++
    "\t\t\t\t}\n" ++
    "\t\t\t\tErr(BadEvent) => { nav: m.nav, route: m.route, tab: m.tab, tabs: m.tabs, made: m.made }\n" ++
    "\t\t\t}\n" ++
    "\t}\n" ++
    "\n" ++
    "# A link from outside (`link` on `boink.nav`): the stack becomes the page of its URL, with the pages\n" ++
    "# above it below; the host selects the tab of the URL and keeps the pages of that tab.\n" ++
    "linked! : Str, Ctx(Model) => {}\n" ++
    "linked! = |e, ctx|\n" ++
    "\tmatch Router.link(e) {\n" ++
    "\t\tOk(url) => Router.reset!(ctx, parents(Route.parse(url)).map(Route.href).append(url))\n" ++
    "\t\tErr(NotLink) => {}\n" ++
    "\t}\n" ++
    "\n" ++
    "# The exit of a screen: the native container plays it and tells its end.\n" ++
    "screen_exit : {} -> MobileAnim\n" ++
    "screen_exit = |_| MobileAnim.screen({})\n";

const Gen = struct {
    s: *Scan,
    pages: []const PageX,
    variants: []const Variant,
    not_found: bool,

    /// NV4: the stack form (a mobile target): the open pages are the `screen`s of a `stack`.
    fn stack(g: *const Gen) bool {
        return g.s.opts.schema.stack;
    }

    /// NV8: a page of the stack form declares `screen` (docs/MOBILE_NAVIGATION_DESIGN.md 4.6): the router
    /// gives each `screen` its `present`. With none, the text is that of NV4.
    fn presents(g: *const Gen) bool {
        if (!g.stack()) return false;
        for (g.pages) |p| if (g.fileOf(p).info.screen) return true;
        return false;
    }

    /// NV11: the root layout of the stack form declares `tabs` (docs/MOBILE_NAVIGATION_DESIGN.md 4.3): each tab
    /// has its own stack. With none, the text is that of NV4.
    fn tabbed(g: *const Gen) bool {
        if (!g.stack() or g.s.nodes.items.len == 0 or g.s.nodes.items[0].layout == null) return false;
        return g.layoutFile(0).info.tabs;
    }

    /// The route and the `nav` that a page or a layout below the root gets: in the stack form
    /// those of its own entry, so a covered page does not see the URL of the top one.
    fn routeNav(g: *const Gen) []const u8 {
        return if (g.stack()) " route={e.route} nav={e.nav}" else " route={route} nav={nav}";
    }

    fn prefix(g: *const Gen) []const u8 {
        const w = g.s.opts.web;
        if (w.urls == .hash) return "#";
        if (std.mem.eql(u8, w.base, "/")) return "";
        return w.base;
    }

    fn fileOf(g: *const Gen, p: PageX) FileX {
        return g.s.files.items[p.file];
    }

    fn segsOf(g: *const Gen, p: PageX) []const Seg {
        return g.s.nodes.items[g.fileOf(p).node].segs;
    }

    // ---- Route.roc ----

    fn routeRoc(g: *Gen) ![]const u8 {
        const a = g.s.a;
        var o: std.ArrayList(u8) = .empty;
        const pre = g.prefix();
        try o.print(a, "## Generated by boink from {s}/: the route of each page, `parse` and `href`. Do not\n## edit: a page is a `Page.boink` under {s}/.\nimport core.Router\n", .{ dir_name, dir_name });
        var types: std.ArrayList([]const u8) = .empty;
        for (g.pages) |p| try appTypes(a, p.params, &types);
        for (types.items) |t| try o.print(a, "import {s}\n", .{t});
        try o.appendSlice(a, "\n## Where the app is: one tag per page, its parameters as a record.\nRoute := [");
        for (g.pages, 0..) |p, k| {
            if (k > 0) try o.appendSlice(a, ", ");
            try o.appendSlice(a, p.tag);
            if (p.params.len > 0) try o.print(a, "({s})", .{try paramsType(a, p.params)});
        }
        if (g.not_found) try o.print(a, "{s}NotFound(Str)", .{if (g.pages.len > 0) ", " else ""});
        try o.appendSlice(a, "].{\n\tis_eq : _\n\n");
        // href
        try o.print(a, "\t## The URL of a route: {s}its segments, each percent-encoded, with no trailing `/`.\n", .{if (pre.len == 0) "" else try std.fmt.allocPrint(a, "`{s}`, then ", .{pre})});
        try o.appendSlice(a, "\thref : Route -> Str\n\thref = |r|\n\t\tmatch r {\n");
        var needs_opt = false;
        for (g.pages) |p| {
            try o.print(a, "\t\t\t{s}{s} => at({s})\n", .{ p.tag, if (p.params.len > 0) "(q)" else "", try g.hrefList(p, &needs_opt) });
        }
        if (g.not_found) try o.print(a, "\t\t\tNotFound(path) => {s}\n", .{if (pre.len == 0) "path" else try std.fmt.allocPrint(a, "\"{s}${{path}}\"", .{pre})});
        try o.appendSlice(a, "\t\t}\n\n");
        // parse
        try o.print(a, "\t## The route of a URL{s}: its path against each page in priority order (static\n\t## segments first, then typed, `Str`, optional and rest segments). One trailing `/` is\n\t## ignored.{s}\n", .{
            if (pre.len == 0) "" else try std.fmt.allocPrint(a, " (with `{s}` before its path or not)", .{pre}),
            if (g.not_found) " A URL that no page matches is `NotFound(path)`." else "",
        });
        try o.appendSlice(a, "\tparse : Str -> Route\n");
        const url = if (pre.len == 0) "url" else "unprefixed(url)";
        if (g.not_found) {
            try o.print(a, "\tparse = |url| {{\n\t\tpath = Router.path({s})\n\t\tparse_0(Router.segments(path), path)\n\t}}\n}}\n", .{url});
        } else {
            try o.print(a, "\tparse = |url| parse_0(Router.segments({s}))\n}}\n", .{url});
        }
        // at
        try o.appendSlice(a, "\n# The URL of the segments.\nat : List(Str) -> Str\n");
        if (pre.len == 0 or std.mem.eql(u8, pre, "#")) {
            try o.print(a, "at = |segments| \"{s}/${{Str.join_with(segments, \"/\")}}\"\n", .{pre});
        } else {
            try o.print(a, "at = |segments| if (segments == []) \"{s}\" else \"{s}/${{Str.join_with(segments, \"/\")}}\"\n", .{ pre, pre });
        }
        if (needs_opt) try o.appendSlice(a, "\n# An optional segment: none when it is missing.\nopt : Try(Str, [Missing]) -> List(Str)\nopt = |t|\n\tmatch t {\n\t\tOk(s) => [s]\n\t\tErr(Missing) => []\n\t}\n");
        if (pre.len > 0) {
            try o.print(a, "\n# The URL less `{s}` when it starts with it{s}.\nunprefixed : Str -> Str\n", .{ pre, if (std.mem.eql(u8, pre, "#")) "" else " as a whole segment" });
            if (std.mem.eql(u8, pre, "#")) {
                try o.appendSlice(a, "unprefixed = |url| url.drop_prefix(\"#\")\n");
            } else {
                try o.print(a, "unprefixed = |url| {{\n\trest = url.drop_prefix(\"{s}\")\n\tif (url.starts_with(\"{s}\") and (rest == \"\" or rest.starts_with(\"/\") or rest.starts_with(\"?\") or rest.starts_with(\"#\"))) rest else url\n}}\n", .{ pre, pre });
            }
        }
        try g.parseFns(&o);
        try g.expects(&o);
        return o.items;
    }

    /// The segments of a page's URL as a `List(Str)` expression (`q` is its parameters).
    fn hrefList(g: *const Gen, p: PageX, needs_opt: *bool) ![]const u8 {
        const a = g.s.a;
        var pieces: std.ArrayList([]const u8) = .empty;
        var singles: std.ArrayList([]const u8) = .empty;
        const flush = struct {
            fn f(al: Allocator, ps: *std.ArrayList([]const u8), ss: *std.ArrayList([]const u8)) !void {
                if (ss.items.len == 0) return;
                var t: std.ArrayList(u8) = .empty;
                try t.append(al, '[');
                for (ss.items, 0..) |x, k| {
                    if (k > 0) try t.appendSlice(al, ", ");
                    try t.appendSlice(al, x);
                }
                try t.append(al, ']');
                try ps.append(al, t.items);
                ss.clearRetainingCapacity();
            }
        }.f;
        for (g.segsOf(p)) |sg| switch (sg.kind) {
            .group => {},
            .static => try singles.append(a, try std.fmt.allocPrint(a, "\"{s}\"", .{sg.name})),
            .param => try singles.append(a, try encoded(a, try std.fmt.allocPrint(a, "q.{s}", .{sg.name}), sg.ty)),
            .optional => {
                try flush(a, &pieces, &singles);
                needs_opt.* = true;
                const f = if (sg.ty.len == 0) "Router.encode_segment" else try std.fmt.allocPrint(a, "|v| {s}", .{try encoded(a, "v", sg.ty)});
                try pieces.append(a, try std.fmt.allocPrint(a, "opt(q.{s}.map_ok({s}))", .{ sg.name, f }));
            },
            .rest => {
                try flush(a, &pieces, &singles);
                try pieces.append(a, try std.fmt.allocPrint(a, "q.{s}.map(Router.encode_segment)", .{sg.name}));
            },
        };
        try flush(a, &pieces, &singles);
        if (pieces.items.len == 0) return "[]";
        if (pieces.items.len == 1) return pieces.items[0];
        var t: std.ArrayList(u8) = .empty;
        try t.appendSlice(a, "List.join([");
        for (pieces.items, 0..) |x, k| {
            if (k > 0) try t.appendSlice(a, ", ");
            try t.appendSlice(a, x);
        }
        try t.appendSlice(a, "])");
        return t.items;
    }

    /// The parse functions: one `match` per run of arms up to an arm with a typed segment,
    /// whose `from_str` failing goes on to the next function.
    fn parseFns(g: *const Gen, o: *std.ArrayList(u8)) !void {
        const a = g.s.a;
        const args: []const u8 = if (g.not_found) "segments, path" else "segments";
        const sig: []const u8 = if (g.not_found) "List(Str), Str -> Route" else "List(Str) -> Route";
        var k: usize = 0;
        var fn_no: usize = 0;
        while (true) {
            try o.print(a, "\n{s}parse_{d} : {s}\nparse_{d} = |{s}|\n\tmatch segments {{\n", .{
                if (fn_no == 0) "# The pages in priority order.\n" else "",
                fn_no,
                sig,
                fn_no,
                args,
            });
            // Where a URL goes that no arm here takes: the next function, or `NotFound`.
            var cover: Cover = .{};
            var more = false;
            while (k < g.variants.len) {
                const v = g.variants[k];
                k += 1;
                cover.add(v.items, true);
                const next = if (k < g.variants.len) try std.fmt.allocPrint(a, "parse_{d}({s})", .{ fn_no + 1, args }) else "NotFound(path)";
                if (try g.arm(o, v, next)) {
                    more = k < g.variants.len;
                    break;
                }
            }
            if (!cover.full()) {
                if (more) {
                    try o.print(a, "\t\t_ => parse_{d}({s})\n", .{ fn_no + 1, args });
                } else if (g.not_found) {
                    try o.appendSlice(a, "\t\t_ => NotFound(path)\n");
                }
            }
            try o.appendSlice(a, "\t}\n");
            fn_no += 1;
            if (!more) break;
        }
    }

    /// One arm of a parse function; true when it has a typed segment (its function ends).
    fn arm(g: *const Gen, o: *std.ArrayList(u8), v: Variant, next: []const u8) !bool {
        const a = g.s.a;
        const p = g.pages[v.page];
        var pat: std.ArrayList(u8) = .empty;
        try pat.append(a, '[');
        var typed: std.ArrayList(Item) = .empty;
        for (v.items, 0..) |it, k| {
            if (k > 0) try pat.appendSlice(a, ", ");
            switch (it.cls) {
                .static => try pat.print(a, "\"{s}\"", .{it.text}),
                .str => try pat.print(a, "p{d}", .{it.param}),
                .typed => {
                    try pat.print(a, "p{d}", .{it.param});
                    try typed.append(a, it);
                },
                .rest => try pat.print(a, ".. as p{d}", .{it.param}),
            }
        }
        try pat.append(a, ']');
        // The value: the page's tag and its parameters.
        var val: std.ArrayList(u8) = .empty;
        try val.appendSlice(a, p.tag);
        if (p.params.len > 0) {
            try val.appendSlice(a, "({ ");
            for (p.params, 0..) |pr, k| {
                if (k > 0) try val.appendSlice(a, ", ");
                const item: ?Item = for (v.items) |it| {
                    if (it.cls != .static and it.param == k) break it;
                } else null;
                const x = if (item) |it| try std.fmt.allocPrint(a, "{s}{d}", .{ if (it.cls == .typed) "v" else "p", k }) else "";
                if (pr.kind == .optional) {
                    if (item == null) try val.print(a, "{s}: Err(Missing)", .{pr.name}) else try val.print(a, "{s}: Ok({s})", .{ pr.name, x });
                } else try val.print(a, "{s}: {s}", .{ pr.name, x });
            }
            try val.appendSlice(a, " })");
        }
        if (typed.items.len == 0) {
            try o.print(a, "\t\t{s} => {s}\n", .{ pat.items, val.items });
            return false;
        }
        try o.print(a, "\t\t{s} =>\n", .{pat.items});
        if (typed.items.len == 1) {
            const it = typed.items[0];
            try o.print(a, "\t\t\tmatch {s}.from_str(p{d}) {{\n\t\t\t\tOk(v{d}) => {s}\n\t\t\t\tErr(_) => {s}\n\t\t\t}}\n", .{ it.text, it.param, it.param, val.items, next });
        } else {
            var sc: std.ArrayList(u8) = .empty;
            var ok: std.ArrayList(u8) = .empty;
            for (typed.items, 0..) |it, k| {
                if (k > 0) {
                    try sc.appendSlice(a, ", ");
                    try ok.appendSlice(a, ", ");
                }
                try sc.print(a, "{s}.from_str(p{d})", .{ it.text, it.param });
                try ok.print(a, "Ok(v{d})", .{it.param});
            }
            try o.print(a, "\t\t\tmatch ({s}) {{\n\t\t\t\t({s}) => {s}\n\t\t\t\t_ => {s}\n\t\t\t}}\n", .{ sc.items, ok.items, val.items, next });
        }
        return true;
    }

    /// `expect Route.parse(Route.href(r)) == r` for one value of each tag (both choices of
    /// an optional segment), when that URL goes to its own page: a page before it in
    /// priority may take the sample URL (a `[slug]` takes the sample of a `[...rest]` below
    /// it), and an app type has no sample.
    fn expects(g: *const Gen, o: *std.ArrayList(u8)) !void {
        const a = g.s.a;
        var first = true;
        for (g.pages, 0..) |p, pi| {
            var done = false;
            for (p.variants.items) |v| {
                if (done and !hasOpt(p)) break;
                // The sample segments: each parameter's sample text; a rest takes 0 to 2.
                var rest_n: usize = 0;
                while (rest_n <= 2) : (rest_n += 1) {
                    const segs = try g.sample(v, rest_n) orelse break;
                    const hit = g.firstMatch(segs) orelse break;
                    if (hit != pi) {
                        if (!hasRest(v)) break;
                        continue;
                    }
                    if (first) try o.appendSlice(a, "\n# A route's URL parses back to the route.\n");
                    first = false;
                    const val = try g.sampleValue(p, v, rest_n);
                    try o.print(a, "expect Route.parse(Route.href({s})) == {s}\n", .{ val, val });
                    done = true;
                    break;
                }
            }
        }
    }

    fn hasOpt(p: PageX) bool {
        for (p.params) |pr| if (pr.kind == .optional) return true;
        return false;
    }

    fn hasRest(v: Variant) bool {
        for (v.items) |it| if (it.cls == .rest) return true;
        return false;
    }

    /// The decoded segments of a variant's sample URL: `a b` for a `Str`, `1` for an
    /// integer; null for an app type.
    fn sample(g: *const Gen, v: Variant, rest_n: usize) !?[]const []const u8 {
        const a = g.s.a;
        var out: std.ArrayList([]const u8) = .empty;
        for (v.items) |it| switch (it.cls) {
            .static => try out.append(a, it.text),
            .str => try out.append(a, "a b"),
            .typed => {
                if (!isInt(it.text)) return null;
                try out.append(a, "1");
            },
            .rest => {
                var k: usize = 0;
                while (k < rest_n) : (k += 1) try out.append(a, "a b");
            },
        };
        return out.items;
    }

    /// The page that `parse` gives for decoded segments: the first variant in priority
    /// order whose pattern and types take them; null when it depends on an app type.
    fn firstMatch(g: *const Gen, segs: []const []const u8) ?usize {
        for (g.variants) |v| {
            var k: usize = 0;
            const ok = for (v.items) |it| {
                switch (it.cls) {
                    .rest => {
                        k = segs.len;
                        break true;
                    },
                    else => {},
                }
                if (k >= segs.len) break false;
                const x = segs[k];
                k += 1;
                switch (it.cls) {
                    .static => if (!std.mem.eql(u8, x, it.text)) break false,
                    .str => {},
                    .typed => {
                        if (!isInt(it.text)) return null;
                        if (!intText(x, it.text[0] == 'I')) break false;
                    },
                    .rest => unreachable,
                }
            } else k == segs.len;
            if (ok) return v.page;
        }
        return null;
    }

    fn sampleValue(g: *const Gen, p: PageX, v: Variant, rest_n: usize) ![]const u8 {
        const a = g.s.a;
        if (p.params.len == 0) return p.tag;
        var o: std.ArrayList(u8) = .empty;
        try o.print(a, "{s}({{ ", .{p.tag});
        for (p.params, 0..) |pr, k| {
            if (k > 0) try o.appendSlice(a, ", ");
            const present = for (v.items) |it| {
                if (it.cls != .static and it.param == k) break true;
            } else false;
            const one: []const u8 = if (pr.ty.len == 0) "\"a b\"" else "1";
            switch (pr.kind) {
                .optional => if (present) try o.print(a, "{s}: Ok({s})", .{ pr.name, one }) else try o.print(a, "{s}: Err(Missing)", .{pr.name}),
                .rest => {
                    try o.print(a, "{s}: [", .{pr.name});
                    var n: usize = 0;
                    while (n < rest_n) : (n += 1) try o.print(a, "{s}\"a b\"", .{if (n > 0) ", " else ""});
                    try o.append(a, ']');
                },
                else => try o.print(a, "{s}: {s}", .{ pr.name, one }),
            }
        }
        try o.appendSlice(a, " })");
        return o.items;
    }

    // ---- Routes.boink ----

    /// A level of the page union: the root, or a layout's subtree.
    fn levelOf(g: *const Gen, node: usize) usize {
        var at: ?usize = g.s.nodes.items[node].parent;
        while (at) |x| : (at = g.s.nodes.items[x].parent) if (g.s.nodes.items[x].layout != null) return x;
        return 0;
    }

    /// The level that holds a page: its own directory's layout, else the nearest above.
    fn pageLevel(_: *const Gen, p: PageX) usize {
        return if (p.chain.len > 0) p.chain[p.chain.len - 1] else 0;
    }

    /// The tree levels below level `lv` (nodes with a layout whose level is `lv`).
    fn subLevels(g: *const Gen, lv: usize) ![]const usize {
        var out: std.ArrayList(usize) = .empty;
        for (g.s.nodes.items, 0..) |n, k| {
            if (k == 0 or n.layout == null or n.bad) continue;
            if (g.levelOf(k) == lv) try out.append(g.s.a, k);
        }
        return out.items;
    }

    fn layoutFile(g: *const Gen, node: usize) FileX {
        return g.s.files.items[g.s.nodes.items[node].layout.?];
    }

    fn hasModel(g: *const Gen, node: usize) bool {
        const lf = g.s.nodes.items[node].layout orelse return false;
        return g.s.files.items[lf].info.fields != null;
    }

    /// The union type of level `lv` (`Page` for the root, else the layout's tree tag).
    fn unionName(g: *const Gen, lv: usize) []const u8 {
        return if (lv == 0) "Page" else g.s.nodes.items[lv].tree_tag;
    }

    fn pageTypeArgs(g: *const Gen, p: PageX) ![]const u8 {
        const a = g.s.a;
        var o: std.ArrayList(u8) = .empty;
        const f = g.fileOf(p);
        if (p.params.len > 0) try o.appendSlice(a, try paramsType(a, p.params));
        if (f.info.fields != null) {
            if (o.items.len > 0) try o.appendSlice(a, ", ");
            try o.print(a, "{s}.Model", .{f.module});
        }
        return o.items;
    }

    fn unionType(g: *const Gen, lv: usize) ![]const u8 {
        const a = g.s.a;
        var o: std.ArrayList(u8) = .empty;
        try o.print(a, "{s} : [", .{g.unionName(lv)});
        var first = true;
        for (g.pages) |p| if (g.pageLevel(p) == lv) {
            if (!first) try o.appendSlice(a, ", ");
            first = false;
            const args = try g.pageTypeArgs(p);
            try o.appendSlice(a, p.tag);
            if (args.len > 0) try o.print(a, "({s})", .{args});
        };
        for (try g.subLevels(lv)) |sub| {
            if (!first) try o.appendSlice(a, ", ");
            first = false;
            const n = g.s.nodes.items[sub];
            try o.appendSlice(a, n.tree_tag);
            if (n.params.len > 0) try o.print(a, "({s}, {s})", .{ try paramsType(a, n.params), n.tree_tag }) else try o.print(a, "({s})", .{n.tree_tag});
        }
        if (lv == 0 and g.not_found) {
            if (!first) try o.appendSlice(a, ", ");
            try o.appendSlice(a, "NotFound");
        }
        try o.appendSlice(a, "]\n");
        return o.items;
    }

    /// `{ lang: p.lang }`: a layout's parameters from its page's `p`.
    fn layoutParams(g: *const Gen, node: usize) ![]const u8 {
        const a = g.s.a;
        var o: std.ArrayList(u8) = .empty;
        try o.appendSlice(a, "{ ");
        for (g.s.nodes.items[node].params, 0..) |pr, k| {
            if (k > 0) try o.appendSlice(a, ", ");
            try o.print(a, "{s}: p.{s}", .{ pr.name, pr.name });
        }
        try o.appendSlice(a, " }");
        return o.items;
    }

    /// The trees from the root level down to a page's level (`levels` of its chain, the
    /// root layout left out).
    fn trees(_: *const Gen, p: PageX) []const usize {
        if (p.chain.len > 0 and p.chain[0] == 0) return p.chain[1..];
        return p.chain;
    }

    /// The value of the page union for a page: its trees, then its tag.
    fn pageValue(g: *const Gen, p: PageX) ![]const u8 {
        const a = g.s.a;
        var o: std.ArrayList(u8) = .empty;
        const ts = g.trees(p);
        for (ts) |t| {
            const n = g.s.nodes.items[t];
            if (n.params.len > 0) try o.print(a, "{s}({s}, ", .{ n.tree_tag, try g.layoutParams(t) }) else try o.print(a, "{s}(", .{n.tree_tag});
        }
        const f = g.fileOf(p);
        try o.appendSlice(a, p.tag);
        const has_p = p.params.len > 0;
        const has_m = f.info.fields != null;
        if (has_p or has_m) {
            try o.append(a, '(');
            if (has_p) try o.appendSlice(a, "p");
            if (has_m) try o.print(a, "{s}{s}.init({s})", .{ if (has_p) ", " else "", f.module, if (has_p) "p" else "{}" });
            try o.append(a, ')');
        }
        for (ts) |_| try o.append(a, ')');
        return o.items;
    }

    /// The pattern of a page in the page union; `bind_p`: bind its parameters to `p`.
    fn pagePattern(g: *const Gen, p: PageX, bind_p: bool) ![]const u8 {
        const a = g.s.a;
        var o: std.ArrayList(u8) = .empty;
        const ts = g.trees(p);
        for (ts) |t| {
            const n = g.s.nodes.items[t];
            if (n.params.len > 0) try o.print(a, "{s}(_, ", .{n.tree_tag}) else try o.print(a, "{s}(", .{n.tree_tag});
        }
        try o.appendSlice(a, p.tag);
        const has_p = p.params.len > 0;
        const has_m = g.fileOf(p).info.fields != null;
        if (has_p or has_m) {
            try o.append(a, '(');
            if (has_p) try o.appendSlice(a, if (bind_p) "p" else "_");
            if (has_m) try o.appendSlice(a, if (has_p) ", _" else "_");
            try o.append(a, ')');
        }
        for (ts) |_| try o.append(a, ')');
        return o.items;
    }

    /// `{ root: m.layouts.root, posts: m.layouts.posts }`: the states of the layouts above
    /// `node` (with `self`, its own too), as its file names them.
    fn layoutsArg(g: *const Gen, chain: []const usize) ![]const u8 {
        const a = g.s.a;
        var o: std.ArrayList(u8) = .empty;
        var n: usize = 0;
        for (chain) |c| if (g.hasModel(c)) {
            try o.print(a, "{s}{s}: m.layouts.{s}", .{ if (n > 0) ", " else "{ ", g.s.nodes.items[c].state, g.s.nodes.items[c].key });
            n += 1;
        };
        if (n == 0) return "{}";
        try o.appendSlice(a, " }");
        return o.items;
    }

    /// `parents` (the stack form): for each route, the pages above its page, the first first. A page is
    /// above another when its path (groups left out) is a shorter start of the other's.
    fn parentsFn(g: *const Gen, o: *std.ArrayList(u8)) !void {
        const a = g.s.a;
        const path = struct {
            fn f(al: Allocator, segs: []const Seg) ![]const Seg {
                var out: std.ArrayList(Seg) = .empty;
                for (segs) |sg| if (sg.kind != .group) try out.append(al, sg);
                return out.items;
            }
        }.f;
        try o.appendSlice(a, "\n# The pages above the page of a route, the first first: a link opens with them below it.\nparents : Route -> List(Route)\nparents = |r|\n\tmatch r {\n");
        for (g.pages) |p| {
            const mine = try path(a, g.segsOf(p));
            var list: std.ArrayList(u8) = .empty;
            var bound = false;
            var len: usize = 0;
            while (len < mine.len) : (len += 1) {
                for (g.pages) |q| {
                    const theirs = try path(a, g.segsOf(q));
                    if (theirs.len != len) continue;
                    const starts = for (theirs, mine[0..len]) |x, y| {
                        if (x.kind != y.kind or !std.mem.eql(u8, x.name, y.name) or !std.mem.eql(u8, x.ty, y.ty)) break false;
                    } else true;
                    if (!starts) continue;
                    if (list.items.len > 0) try list.appendSlice(a, ", ");
                    try list.appendSlice(a, q.tag);
                    if (q.params.len > 0) {
                        bound = true;
                        try list.appendSlice(a, "({ ");
                        for (q.params, 0..) |pr, k| try list.print(a, "{s}{s}: p.{s}", .{ if (k > 0) ", " else "", pr.name, pr.name });
                        try list.appendSlice(a, " })");
                    }
                    break;
                }
            }
            try o.print(a, "\t\t{s}{s} => [{s}]\n", .{ p.tag, if (p.params.len == 0) "" else if (bound) "(p)" else "(_)", list.items });
        }
        if (g.not_found) {
            // No page matches: the first page below, so Back leads into the app.
            const root: []const u8 = for (g.pages) |p| {
                if (p.params.len == 0 and (try path(a, g.segsOf(p))).len == 0) break p.tag;
            } else "";
            try o.print(a, "\t\tNotFound(_) => [{s}]\n", .{root});
        }
        try o.appendSlice(a, "\t}\n");
    }

    fn routesBoink(g: *Gen) ![]const u8 {
        const a = g.s.a;
        var o: std.ArrayList(u8) = .empty;
        try o.appendSlice(a, "<script lang=\"roc\">\nimport core.Router\nimport Route\n");
        var types: std.ArrayList([]const u8) = .empty;
        for (g.pages) |p| try appTypes(a, p.params, &types);
        for (g.s.nodes.items) |n| if (!n.bad) if (n.layout) |lf| {
            try o.print(a, "import {s}\n", .{g.s.files.items[lf].module});
        };
        for (g.pages) |p| try o.print(a, "import {s}\n", .{g.fileOf(p).module});
        for (types.items) |t| try o.print(a, "import {s}\n", .{t});
        if (g.stack()) try o.appendSlice(a, "import mobile.MobileAnim\n");
        if (g.presents() or g.tabbed()) try o.appendSlice(a, "import mobile.Mobile\n");
        try o.print(a, "\n# Generated by boink from {s}/: the router of the app (docs/TEMPLATES_DESIGN.md 4.6). Do not\n# edit: the pages and layouts are the files under {s}/.\n", .{ dir_name, dir_name });
        // The page union, level by level.
        try o.appendSlice(a, try g.unionType(0));
        var levels: std.ArrayList(usize) = .empty;
        try levels.appendSlice(a, try g.subLevels(0));
        var li: usize = 0;
        while (li < levels.items.len) : (li += 1) {
            const lv = levels.items[li];
            try o.appendSlice(a, "\n");
            try o.appendSlice(a, try g.unionType(lv));
            try levels.appendSlice(a, try g.subLevels(lv));
        }
        // Layouts and Model.
        try o.appendSlice(a, "\nLayouts : {");
        var nl: usize = 0;
        for (g.s.nodes.items, 0..) |n, k| if (!n.bad and g.hasModel(k)) {
            try o.print(a, "{s}{s} : {s}.Model", .{ if (nl > 0) ", " else " ", n.key, g.layoutFile(k).module });
            nl += 1;
        };
        try o.appendSlice(a, if (nl > 0) " }\n" else "}\n");
        if (g.tabbed()) {
            try o.appendSlice(a, "\n# An open page of the native stack: its own `nav` (the URL of its entry), route and state.\n" ++
                "Entry : { id : U64, nav : Router.Nav, route : Route, page : Page }\n" ++
                "\n# A tab of the root layout's `tabs` with its own stack, the last on top (docs/MOBILE_NAVIGATION_DESIGN.md 4.3); no entry before its first selection.\n" ++
                "TabStack : { n : U64, title : Str, icon : Mobile.Icon, stack : List(Entry) }\n" ++
                "\n# The tabs; `tab` is the active one, `nav` and `route` those of its top entry; `made` is the `id` of the next entry.\n" ++
                "Model : { nav : Router.Nav, route : Route, tab : U64, tabs : List(TabStack), made : U64, layouts : Layouts }\n");
        } else if (g.stack()) {
            try o.appendSlice(a, "\n# An open page of the native stack: its own `nav` (the URL of its entry), route and state.\n" ++
                "Entry : { id : U64, nav : Router.Nav, route : Route, page : Page }\n" ++
                "\n# The open pages, the last on top (docs/MOBILE_NAVIGATION_DESIGN.md 3.1); `made` is the `id` of the next entry.\n" ++
                "Model : { nav : Router.Nav, route : Route, stack : List(Entry), made : U64, layouts : Layouts }\n");
        } else try o.appendSlice(a, "\nModel : { nav : Router.Nav, route : Route, page : Page, layouts : Layouts }\n");
        // page_of
        try o.appendSlice(a, "\n# Each page's state from its parameters (its `init`), in the trees of its layouts.\npage_of : Route -> Page\npage_of = |r|\n\tmatch r {\n");
        for (g.pages) |p| try o.print(a, "\t\t{s}{s} => {s}\n", .{ p.tag, if (p.params.len > 0) "(p)" else "", try g.pageValue(p) });
        if (g.not_found) try o.appendSlice(a, "\t\tNotFound(_) => NotFound\n");
        try o.appendSlice(a, "\t}\n");
        // present_of (NV8)
        if (g.presents()) {
            try o.appendSlice(a, "\n# How each page opens on the native stack (its `screen`): a push, a sheet or a cover.\npresent_of : Route -> Mobile.Present\npresent_of = |r|\n\tmatch r {\n");
            var n: usize = 0;
            for (g.pages) |p| if (g.fileOf(p).info.screen) {
                try o.print(a, "\t\t{s}{s} => {s}.screen.present\n", .{ p.tag, if (p.params.len > 0) "(_)" else "", g.fileOf(p).module });
                n += 1;
            };
            if (n < g.pages.len or g.not_found) try o.appendSlice(a, "\t\t_ => Push\n");
            try o.appendSlice(a, "\t}\n");
        }
        // verdict_of
        try g.verdictFn(&o);
        if (g.stack()) {
            try g.parentsFn(&o);
            try o.appendSlice(a, if (g.tabbed()) tabs_fns else stack_fns);
        } else try o.appendSlice(a, "\n" ++
            "is_shown : Model -> Bool\n" ++
            "is_shown = |m|\n" ++
            "\tmatch verdict_of(m) {\n" ++
            "\t\tShow => Bool.True\n" ++
            "\t\tRedirect(_) => Bool.False\n" ++
            "\t}\n" ++
            "\n" ++
            "# The key of the guard effect: \"\" while the page shows, else where it sends the app.\n" ++
            "verdict_key : Model -> Str\n" ++
            "verdict_key = |m|\n" ++
            "\tmatch verdict_of(m) {\n" ++
            "\t\tShow => \"\"\n" ++
            "\t\tRedirect(r) => Route.href(r)\n" ++
            "\t}\n" ++
            "\n" ++
            "enforce! : Model, Ctx(Model) => {}\n" ++
            "enforce! = |m, ctx|\n" ++
            "\tmatch verdict_of(m) {\n" ++
            "\t\tRedirect(r) => Router.replace!(ctx, Route.href(r))\n" ++
            "\t\tShow => {}\n" ++
            "\t}\n" ++
            "\n" ++
            "# A navigation the host reports on `boink.nav`: the new `nav`, its route, and a new page\n" ++
            "# state only for a new route value (a query or fragment change keeps the page's state).\n" ++
            "next : Model, Str -> { nav : Router.Nav, route : Route, page : Page }\n" ++
            "next = |m, e|\n" ++
            "\tmatch Router.event(e) {\n" ++
            "\t\tOk(Nav(ev)) => {\n" ++
            "\t\t\tnav = Router.apply(m.nav, ev)\n" ++
            "\t\t\tr = Route.parse(nav.url)\n" ++
            "\t\t\t{ nav, route: r, page: if (r == m.route) m.page else page_of(r) }\n" ++
            "\t\t}\n" ++
            "\t\tOk(Held(ev)) => { nav: { ..m.nav, held: Held(ev) }, route: m.route, page: m.page }\n" ++
            "\t\tOk(Stay) => { nav: { ..m.nav, held: None }, route: m.route, page: m.page }\n" ++
            "\t\tErr(BadEvent) => { nav: m.nav, route: m.route, page: m.page }\n" ++
            "\t}\n");
        try o.appendSlice(a, "</script>\n" ++
            "\n" ++
            "<script module lang=\"roc\">\n");
        // RT5: the Blitz host passes the app's arguments (one a line); `--route=URL` is the deep link.
        const blitz = std.mem.eql(u8, g.s.opts.schema.name, "blitz");
        if (blitz) {
            try o.appendSlice(a, "# The first model from the app's arguments, one a line: `--route=URL` gives the URL (`/` with\n" ++
                "# none); the root layout's `init` gets the arguments.\n" ++
                "start : Str -> Model\n" ++
                "start = |flags| {\n" ++
                "\turl =\n" ++
                "\t\tmatch flags.split_on(\"\\n\").find_first(|l| l.starts_with(\"--route=\")) {\n" ++
                "\t\t\tOk(l) => l.drop_prefix(\"--route=\")\n" ++
                "\t\t\tErr(NotFound) => \"/\"\n" ++
                "\t\t}\n" ++
                "\tr = Route.parse(url)\n");
        } else {
            // A web app on the Blitz host (`--replace-dep` of the web platform, as the Blitz spec
            // driver runs one) gets the app's arguments as its flags: `--route=URL` is its URL.
            try o.appendSlice(a, "# The first model from the flags: line 1 the URL, line 2 the history index, the rest\n" ++
                "# for the root layout's `init`. On the Blitz host the flags are the app's arguments, and\n" ++
                "# `--route=URL` among them gives the URL.\n" ++
                "start : Str -> Model\n" ++
                "start = |flags| {\n" ++
                "\tlines = flags.split_on(\"\\n\")\n" ++
                "\turl =\n" ++
                "\t\tmatch lines.find_first(|l| l.starts_with(\"--route=\")) {\n" ++
                "\t\t\tOk(l) => l.drop_prefix(\"--route=\")\n" ++
                "\t\t\tErr(NotFound) => lines.get(0) ?? \"/\"\n" ++
                "\t\t}\n" ++
                "\tr = Route.parse(url)\n");
        }
        if (g.tabbed()) {
            // NV11: no tab has an entry before the host's first `tab` event (the answer of the command `tabs`).
            try o.print(a, "\tnav = Router.start(url, U64.from_str(lines.get(1) ?? \"0\") ?? 0)\n" ++
                "\t{{ nav, route: r, tab: 0, tabs: {s}.tabs.map_with_index(|t, n| {{ n, title: t.title, icon: t.icon, stack: [] }}), made: 0, layouts: ", .{g.layoutFile(0).module});
        } else if (g.stack()) {
            try o.appendSlice(a, "\tnav = Router.start(url, U64.from_str(lines.get(1) ?? \"0\") ?? 0)\n" ++
                "\t{ nav, route: r, stack: [{ id: 0, nav, route: r, page: page_of(r) }], made: 1, layouts: ");
        } else try o.appendSlice(a, if (blitz) "\t{ nav: Router.start(url, 0), route: r, page: page_of(r), layouts: " else "\t{ nav: Router.start(url, U64.from_str(lines.get(1) ?? \"0\") ?? 0), route: r, page: page_of(r), layouts: ");
        if (nl == 0) try o.appendSlice(a, "{}") else {
            try o.appendSlice(a, "{ ");
            var k2: usize = 0;
            for (g.s.nodes.items, 0..) |n, k| if (!n.bad and g.hasModel(k)) {
                const arg: []const u8 = if (k != 0) "{}" else if (blitz) "flags" else "Str.join_with(lines.drop_first(2), \"\\n\")";
                try o.print(a, "{s}{s}: {s}.init({s})", .{ if (k2 > 0) ", " else "", n.key, g.layoutFile(k).module, arg });
                k2 += 1;
            };
            try o.appendSlice(a, " }");
        }
        try o.appendSlice(a, " }\n}\n");
        const w = g.s.opts.web;
        try o.print(a, "\n" ++
            "# The guards of the shown page, root layout down: `Show`, or the route to replace it with.\n" ++
            "verdict : Model -> [Show, Redirect(Route)]\n" ++
            "verdict = |m| {s}\n" ++
            "\n" ++
            "init! : Str, Ctx(Model) => Model\n" ++
            "init! = |flags, ctx| {{\n" ++
            "\tRouter.start!(ctx, {{ base: \"{s}\", transitions: Bool.False, urls: {s} }})\n" ++
            "{s}" ++
            "\tstart(flags)\n" ++
            "}}\n" ++
            "</script>\n" ++
            "\n", .{ if (g.stack()) "verdict_of({ page: top(m).page, layouts: m.layouts })" else "verdict_of(m)", w.base, if (w.urls == .hash) "Hash" else "Path", if (g.tabbed()) try std.fmt.allocPrint(a, "\t# The root URL of each tab: the host keeps one history for each tab.\n\tctx.port_send!(\"boink.nav\", Str.join_with([\"tabs\"].concat({s}.tabs.map(|t| Route.href(t.route))), \"\\n\"))\n", .{g.layoutFile(0).module}) else "" });
        // The template.
        const grp = g.s.opts.schema.group;
        try o.print(a, "<{s}{s}{s}>\n", .{ grp.tag, if (grp.attrs.len > 0) " " else "", grp.attrs });
        try o.appendSlice(a, "\t<boink:port name=\"boink.nav\" on={|e| {\n" ++
            "\t\tn = next(model, e)\n" ++
            "\t\tnav = n.nav\n" ++
            "\t\troute = n.route\n");
        try o.appendSlice(a, if (g.tabbed()) "\t\ttab = n.tab\n\t\ttabs = n.tabs\n\t\tmade = n.made\n" else if (g.stack()) "\t\tstack = n.stack\n\t\tmade = n.made\n" else "\t\tpage = n.page\n");
        try o.appendSlice(a, "\t}} />\n");
        // After the port of the navigations: that one stays port 0 (a test drives it with `fire_on("port", 0, ...)`).
        if (g.stack()) try o.appendSlice(a, "\t<boink:port name=\"boink.nav\" on={|e, ctx| linked!(e, ctx)} />\n");
        try o.appendSlice(a, "" ++
            "\t<boink:effect key={verdict_key(model)} on={|_, ctx| enforce!(model, ctx)} />\n");
        var ind: usize = 1;
        const root_layout = g.s.nodes.items[0].layout != null;
        if (root_layout) {
            try o.appendNTimes(a, '\t', ind);
            try o.print(a, "<{s}{s} route={{route}} nav={{nav}}>\n", .{ g.layoutFile(0).module, try g.fieldBinds(0, "layouts.root") });
            ind += 1;
        }
        if (g.tabbed()) {
            // NV11: a `tab` for each tab of the root layout, with its icon (an `image`) and its own `stack`.
            const ios = std.mem.eql(u8, g.s.opts.schema.name, "ios");
            for ([_][]const u8{ "<tabs>\n", "\t{#each tabs as t (t.n)}\n", "\t\t<tab title={t.title} selected={t.n == tab}>\n", if (ios) "\t\t\t<image asset={t.icon.asset} ios-symbol={t.icon.ios_symbol} />\n" else "\t\t\t<image asset={t.icon.asset} />\n", "\t\t\t<stack>\n", "\t\t\t\t{#each t.stack as e (e.id)}\n", if (g.presents()) "\t\t\t\t\t<screen out:screen_exit present={present_of(e.route)}>\n" else "\t\t\t\t\t<screen out:screen_exit>\n", "\t\t\t\t\t\t{#if is_shown(e, layouts)}\n" }) |line| {
                try o.appendNTimes(a, '\t', ind);
                try o.appendSlice(a, line);
            }
            try g.matchLevel(&o, 0, "e.page", ind + 7, 0);
            for ([_][]const u8{ "\t\t\t\t\t\t{/if}\n", "\t\t\t\t\t</screen>\n", "\t\t\t\t{/each}\n", "\t\t\t</stack>\n", "\t\t</tab>\n", "\t{/each}\n", "</tabs>\n" }) |line| {
                try o.appendNTimes(a, '\t', ind);
                try o.appendSlice(a, line);
            }
        } else if (g.stack()) {
            // NV4: one `screen` for each open page; its exit is the container's (rule O6).
            for ([_][]const u8{ "<stack>\n", "\t{#each stack as e (e.id)}\n", if (g.presents()) "\t\t<screen out:screen_exit present={present_of(e.route)}>\n" else "\t\t<screen out:screen_exit>\n", "\t\t\t{#if is_shown(e, layouts)}\n" }) |line| {
                try o.appendNTimes(a, '\t', ind);
                try o.appendSlice(a, line);
            }
            try g.matchLevel(&o, 0, "e.page", ind + 4, 0);
            for ([_][]const u8{ "\t\t\t{/if}\n", "\t\t</screen>\n", "\t{/each}\n", "</stack>\n" }) |line| {
                try o.appendNTimes(a, '\t', ind);
                try o.appendSlice(a, line);
            }
        } else {
            try o.appendNTimes(a, '\t', ind);
            try o.appendSlice(a, "{#if is_shown(model)}\n");
            try g.matchLevel(&o, 0, "page", ind + 1, 0);
            try o.appendNTimes(a, '\t', ind);
            try o.appendSlice(a, "{/if}\n");
        }
        if (root_layout) {
            try o.appendNTimes(a, '\t', ind - 1);
            try o.print(a, "</{s}>\n", .{g.layoutFile(0).module});
        }
        try o.print(a, "</{s}>\n", .{grp.tag});
        return o.items;
    }

    /// ` bind:user={layouts.root.user}`, one per field of a layout's `Model`.
    fn fieldBinds(g: *const Gen, node: usize, at: []const u8) ![]const u8 {
        const a = g.s.a;
        var o: std.ArrayList(u8) = .empty;
        const fields = g.layoutFile(node).info.fields orelse return "";
        for (fields) |f| try o.print(a, " bind:{s}={{{s}.{s}}}", .{ f.name, at, f.name });
        return o.items;
    }

    /// ` bind:root={layouts.root}`, one per layout with a `Model` in `chain`.
    fn layoutBinds(g: *const Gen, chain: []const usize) ![]const u8 {
        const a = g.s.a;
        var o: std.ArrayList(u8) = .empty;
        for (chain) |c| if (g.hasModel(c)) try o.print(a, " bind:{s}={{layouts.{s}}}", .{ g.s.nodes.items[c].state, g.s.nodes.items[c].key });
        return o.items;
    }

    /// The layouts strictly above a layout node, root first.
    fn above(g: *const Gen, node: usize) ![]const usize {
        var out: std.ArrayList(usize) = .empty;
        var at: ?usize = g.s.nodes.items[node].parent;
        while (at) |x| : (at = g.s.nodes.items[x].parent) if (g.s.nodes.items[x].layout != null) try out.insert(g.s.a, 0, x);
        return out.items;
    }

    fn matchLevel(g: *const Gen, o: *std.ArrayList(u8), lv: usize, on: []const u8, ind: usize, depth: usize) !void {
        const a = g.s.a;
        try o.appendNTimes(a, '\t', ind);
        try o.print(a, "{{#match {s}}}\n", .{on});
        for (g.pages) |p| if (g.pageLevel(p) == lv) {
            const f = g.fileOf(p);
            const has_p = p.params.len > 0;
            const fields = f.info.fields;
            const m_used = if (fields) |fs| fs.len > 0 else false;
            try o.appendNTimes(a, '\t', ind + 1);
            try o.print(a, "{{:case {s}", .{p.tag});
            if (has_p or fields != null) {
                try o.append(a, '(');
                if (has_p) try o.appendSlice(a, "p");
                if (fields != null) try o.print(a, "{s}{s}", .{ if (has_p) ", " else "", if (m_used) "m" else "_" });
                try o.append(a, ')');
            }
            try o.print(a, "}}<{s}", .{f.module});
            if (fields) |fs| for (fs) |fl| try o.print(a, " bind:{s}={{m.{s}}}", .{ fl.name, fl.name });
            if (has_p) try o.appendSlice(a, " params={p}");
            try o.print(a, "{s}{s} />\n", .{ g.routeNav(), try g.layoutBinds(p.chain) });
        };
        for (try g.subLevels(lv)) |sub| {
            const n = g.s.nodes.items[sub];
            const sname = if (depth == 0) "sub" else try std.fmt.allocPrint(a, "sub{d}", .{depth + 1});
            const lname = if (depth == 0) "lp" else try std.fmt.allocPrint(a, "lp{d}", .{depth + 1});
            try o.appendNTimes(a, '\t', ind + 1);
            if (n.params.len > 0) try o.print(a, "{{:case {s}({s}, {s})}}\n", .{ n.tree_tag, lname, sname }) else try o.print(a, "{{:case {s}({s})}}\n", .{ n.tree_tag, sname });
            const lf = g.layoutFile(sub);
            try o.appendNTimes(a, '\t', ind + 2);
            try o.print(a, "<{s}{s}{s}{s}{s}>\n", .{
                lf.module,
                try g.fieldBinds(sub, try std.fmt.allocPrint(a, "layouts.{s}", .{n.key})),
                if (n.params.len > 0) try std.fmt.allocPrint(a, " params={{{s}}}", .{lname}) else "",
                g.routeNav(),
                try g.layoutBinds(try g.above(sub)),
            });
            try g.matchLevel(o, sub, sname, ind + 3, depth + 1);
            try o.appendNTimes(a, '\t', ind + 2);
            try o.print(a, "</{s}>\n", .{lf.module});
        }
        if (lv == 0 and g.not_found) {
            try o.appendNTimes(a, '\t', ind + 1);
            try o.appendSlice(a, "{:case NotFound}\n");
        }
        try o.appendNTimes(a, '\t', ind);
        try o.appendSlice(a, "{/match}\n");
    }

    /// `verdict_of`: the guards of the shown page, root layout down.
    fn verdictFn(g: *const Gen, o: *std.ArrayList(u8)) !void {
        const a = g.s.a;
        const Arm = struct { pat: []const u8, expr: []const u8 };
        var arms: std.ArrayList(Arm) = .empty;
        var multi = false;
        var all = true;
        for (g.pages) |p| {
            var calls: std.ArrayList([]const u8) = .empty;
            var uses_p = false;
            for (p.chain) |c| {
                const lf = g.layoutFile(c);
                if (!lf.info.guard) continue;
                const n = g.s.nodes.items[c];
                if (n.params.len > 0) uses_p = true;
                try calls.append(a, try std.fmt.allocPrint(a, "{s}.guard({s}, {s})", .{ lf.module, if (n.params.len > 0) try g.layoutParams(c) else "{}", try g.layoutsArg(try g.above(c)) }));
            }
            const f = g.fileOf(p);
            if (f.info.guard) {
                if (p.params.len > 0) uses_p = true;
                try calls.append(a, try std.fmt.allocPrint(a, "{s}.guard({s}, {s})", .{ f.module, if (p.params.len > 0) "p" else "{}", try g.layoutsArg(p.chain) }));
            }
            if (calls.items.len == 0) {
                all = false;
                continue;
            }
            try arms.append(a, .{ .pat = try g.pagePattern(p, uses_p), .expr = try joinVerdicts(a, calls.items, &multi) });
        }
        // `NotFound`: the root layout's guard.
        if (g.not_found) {
            if (g.s.nodes.items[0].layout != null and g.layoutFile(0).info.guard) {
                try arms.append(a, .{ .pat = "NotFound", .expr = try std.fmt.allocPrint(a, "{s}.guard({{}}, {{}})", .{g.layoutFile(0).module}) });
            } else all = false;
        }
        if (multi) try o.appendSlice(a, "\n" ++
            "# The first verdict that is not `Show`.\n" ++
            "first_redirect : List([Show, Redirect(Route)]) -> [Show, Redirect(Route)]\n" ++
            "first_redirect = |verdicts|\n" ++
            "\tmatch verdicts.keep_if(|v| v != Show) {\n" ++
            "\t\t[v, ..] => v\n" ++
            "\t\t[] => Show\n" ++
            "\t}\n");
        try o.appendSlice(a, if (g.stack())
            "\n# The guards of a page, root layout down: `Show`, or the route to replace it with.\nverdict_of : { page : Page, layouts : Layouts } -> [Show, Redirect(Route)]\n"
        else
            "\n# The guards of the shown page, root layout down: `Show`, or the route to replace it with.\nverdict_of : Model -> [Show, Redirect(Route)]\n");
        if (arms.items.len == 0) {
            try o.appendSlice(a, "verdict_of = |_m| Show\n");
            return;
        }
        try o.appendSlice(a, "verdict_of = |m|\n\tmatch m.page {\n");
        for (arms.items) |x| try o.print(a, "\t\t{s} => {s}\n", .{ x.pat, x.expr });
        if (!all) try o.appendSlice(a, "\t\t_ => Show\n");
        try o.appendSlice(a, "\t}\n");
    }
};

/// `x` reads as an integer: digits, with a `-` first when `signed`.
fn intText(x: []const u8, signed: bool) bool {
    const d = if (signed and x.len > 0 and x[0] == '-') x[1..] else x;
    if (d.len == 0) return false;
    for (d) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

fn joinVerdicts(a: Allocator, calls: []const []const u8, multi: *bool) ![]const u8 {
    if (calls.len == 1) return calls[0];
    multi.* = true;
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, "first_redirect([");
    for (calls, 0..) |c, k| {
        if (k > 0) try o.appendSlice(a, ", ");
        try o.appendSlice(a, c);
    }
    try o.appendSlice(a, "])");
    return o.items;
}

/// A parameter's value as a URL segment: an integer as is, any other type encoded.
fn encoded(a: Allocator, x: []const u8, ty: []const u8) ![]const u8 {
    if (isInt(ty)) return std.fmt.allocPrint(a, "{s}.to_str()", .{x});
    if (ty.len > 0) return std.fmt.allocPrint(a, "Router.encode_segment({s}.to_str())", .{x});
    return std.fmt.allocPrint(a, "Router.encode_segment({s})", .{x});
}

// ---- tests ----

fn testScan(a: Allocator, rels: []const []const u8, opts: Options) !Tree {
    var es: std.ArrayList(Entry) = .empty;
    for (rels) |r| {
        const text: []const u8 = if (std.mem.endsWith(u8, r, "Layout.boink")) "<script lang=\"roc\">\nModel : { open : Bool }\n</script>\n<main>{@render children()}</main>\n" else "<p>x</p>\n";
        try es.append(a, .{ .rel = r, .text = text });
    }
    return scan(a, es.items, opts);
}

test "routes: modules, tags, parameters and the layouts above a page" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const t = try testScan(a, &.{ "routes/Layout.boink", "routes/Page.boink", "routes/(auth)/Layout.boink", "routes/(auth)/login/Page.boink", "routes/posts/[id=U64]/Page.boink", "routes/[[lang]]/docs/Page.boink", "routes/[...path]/Page.boink" }, .{});
    try std.testing.expectEqual(@as(u32, 0), t.errors);
    const post = t.byRel("routes/posts/[id=U64]/Page.boink").?;
    try std.testing.expectEqualStrings("RoutesPostsIdPage", post.module);
    try std.testing.expectEqualStrings("{ id : U64 }", post.route.params);
    try std.testing.expectEqual(@as(usize, 1), post.route.layouts.len);
    try std.testing.expectEqualStrings("root", post.route.layouts[0].name);
    const login = t.byRel("routes/(auth)/login/Page.boink").?;
    try std.testing.expectEqualStrings("RoutesAuthLoginPage", login.module);
    try std.testing.expectEqualStrings("auth", login.route.layouts[1].name);
    try std.testing.expectEqualStrings("{ lang : Try(Str, [Missing]) }", t.byRel("routes/[[lang]]/docs/Page.boink").?.route.params);
    // Tags: a group adds nothing; the root catch-all leaves no `NotFound`.
    for ([_][]const u8{ "Login", "PostsId({ id : U64 })", "LangDocs({ lang : Try(Str, [Missing]) })", "Path({ path : List(Str) })" }) |tag|
        try std.testing.expect(std.mem.indexOf(u8, t.route_roc, tag) != null);
    try std.testing.expect(std.mem.indexOf(u8, t.route_roc, "NotFound") == null);
    try std.testing.expect(std.mem.indexOf(u8, t.routes_boink, "<div style=\"display: contents\">") != null);
}

test "routes: the CSP hash of the router root's style attribute is in docs/RECIPES.md" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    const t = try testScan(a, &.{ "routes/Layout.boink", "routes/Page.boink" }, .{});
    // The attribute value that the browser hashes: the text between the quotes of the root's `style`.
    const open = "<div style=\"";
    const at = (std.mem.indexOf(u8, t.routes_boink, open) orelse return error.NoStyleRoot) + open.len;
    const value = t.routes_boink[at..][0 .. std.mem.indexOfScalar(u8, t.routes_boink[at..], '"') orelse return error.NoStyleRoot];
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(value, &digest, .{});
    var b64: [std.base64.standard.Encoder.calcSize(digest.len)]u8 = undefined;
    const want = try std.fmt.allocPrint(a, "'sha256-{s}'", .{std.base64.standard.Encoder.encode(&b64, &digest)});
    // `zig build test` runs in the repo root, `cd zig/boink && zig build test` two levels down.
    const doc = for ([_][]const u8{ "docs/RECIPES.md", "../../docs/RECIPES.md" }) |p| {
        if (std.Io.Dir.cwd().readFileAlloc(io, p, a, .limited(4 << 20))) |text| break text else |_| {}
    } else return error.NoRecipes;
    // Each line of the recipe that has `style-src-attr` names the hash of the value.
    var lines = std.mem.splitScalar(u8, doc, '\n');
    var found: usize = 0;
    while (lines.next()) |line| {
        if (std.mem.indexOf(u8, line, "style-src-attr") == null) continue;
        found += 1;
        if (std.mem.indexOf(u8, line, want) == null) {
            std.debug.print("RECIPES.md: the line with style-src-attr lacks {s} (the hash of `{s}`):\n{s}\n", .{ want, value, line });
            return error.StaleStyleHash;
        }
    }
    try std.testing.expect(found > 0);
}

test "routes: priority, static before typed before Str before rest" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const t = try testScan(a, &.{ "routes/[slug]/Page.boink", "routes/[id=U64]/Page.boink", "routes/new/Page.boink", "routes/[...rest]/Page.boink" }, .{});
    try std.testing.expectEqual(@as(u32, 0), t.errors);
    const r = t.route_roc;
    const new = std.mem.indexOf(u8, r, "[\"new\"] => New").?;
    const id = std.mem.indexOf(u8, r, "match U64.from_str(p0)").?;
    const slug = std.mem.indexOf(u8, r, "[p0] => Slug({ slug: p0 })").?;
    const rest = std.mem.indexOf(u8, r, "[.. as p0] => Rest({ rest: p0 })").?;
    try std.testing.expect(new < id and id < slug and slug < rest);
}

test "routes: the base path or `#` before every URL" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const base = try testScan(a, &.{"routes/about/Page.boink"}, .{ .web = .{ .base = "/docs" } });
    try std.testing.expect(std.mem.indexOf(u8, base.route_roc, "\"/docs/${Str.join_with(segments, \"/\")}\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, base.routes_boink, "base: \"/docs\"") != null);
    const hash = try testScan(a, &.{"routes/about/Page.boink"}, .{ .web = .{ .urls = .hash } });
    try std.testing.expect(std.mem.indexOf(u8, hash.route_roc, "\"#/${Str.join_with(segments, \"/\")}\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, hash.routes_boink, "urls: Hash") != null);
}

test "routes: the static paths (RT16b): static segments, an absent optional, a rest without its values, no parameter" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const t = try testScan(a, &.{
        "routes/Page.boink",                 "routes/about/Page.boink",    "routes/(auth)/login/Page.boink", "routes/[[lang]]/docs/Page.boink",
        "routes/posts/[...rest]/Page.boink", "routes/[id=U64]/Page.boink", "routes/users/[name]/Page.boink", "routes/[...path]/Page.boink",
    }, .{});
    try std.testing.expectEqual(@as(u32, 0), t.errors);
    var want: std.ArrayList(u8) = .empty;
    for (t.statics) |p| try want.print(a, "{s} ", .{p});
    try std.testing.expectEqualStrings("/about /docs /login /posts ", want.items);
}

test "routes: the scan's errors and the fallback warning" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Case = struct { rels: []const []const u8, title: []const u8, at: []const u8 };
    for ([_]Case{
        .{ .rels = &.{ "routes/[a]/Page.boink", "routes/[b]/Page.boink" }, .title = "ROUTE CLASH", .at = "routes/[b]/Page.boink" },
        .{ .rels = &.{ "routes/[[a]]/[[b]]/Page.boink", "routes/[...p]/Page.boink" }, .title = "ROUTE CLASH", .at = "routes/[[a]]/[[b]]/Page.boink" },
        .{ .rels = &.{ "routes/Card.boink", "routes/Page.boink" }, .title = "ROUTE FILE", .at = "routes/Card.boink" },
        .{ .rels = &.{"routes/match/Layout.boink"}, .title = "ROUTE NAME", .at = "routes/match/Layout.boink" },
        .{ .rels = &.{ "routes/posts-id/Page.boink", "routes/posts/[id]/Page.boink" }, .title = "ROUTE NAME", .at = "routes/posts/[id]/Page.boink" },
        .{ .rels = &.{"routes/[id=Slug]/Page.boink"}, .title = "ROUTE PARAM", .at = "routes/[id=Slug]/Page.boink" },
        .{ .rels = &.{"routes/[...a=U8]/Page.boink"}, .title = "ROUTE PARAM", .at = "routes/[...a=U8]/Page.boink" },
        .{ .rels = &.{ "routes/[x]/[x]/Page.boink", "routes/Page.boink" }, .title = "ROUTE PARAM", .at = "routes/[x]/[x]/Page.boink" },
        .{ .rels = &.{ "routes/Page.boink", "routes/[s]/[...r]/Page.boink", "routes/[...p]/Page.boink" }, .title = "ROUTE CLASH", .at = "routes/[...p]/Page.boink" },
    }) |c| {
        const t = try testScan(a, c.rels, .{});
        std.testing.expect(t.errors > 0) catch |e| {
            std.debug.print("no error for {s}\n", .{c.at});
            return e;
        };
        const m = for (t.messages) |m| {
            if (m.kind == .err) break m;
        } else unreachable;
        try std.testing.expectEqualStrings(c.title, m.title);
        try std.testing.expectEqualStrings(c.at, m.rel);
    }
    // An app type module makes a parameter type.
    try std.testing.expectEqual(@as(u32, 0), (try testScan(a, &.{"routes/[id=Slug]/Page.boink"}, .{ .modules = &.{"Slug"} })).errors);
    // No catch-all: a warning, and `NotFound`.
    const t = try testScan(a, &.{ "routes/Layout.boink", "routes/about/Page.boink" }, .{});
    try std.testing.expectEqual(@as(u32, 0), t.errors);
    try std.testing.expectEqualStrings("ROUTE FALLBACK", t.messages[0].title);
    try std.testing.expectEqualStrings("routes/Layout.boink", t.messages[0].rel);
    try std.testing.expect(std.mem.indexOf(u8, t.route_roc, "NotFound(Str)") != null);
}

test "routes: the app directory of a route file" {
    try std.testing.expectEqualStrings(".", appOf("routes/Page.boink").?.app_dir);
    try std.testing.expectEqualStrings("examples/app", appOf("examples/app/routes/x/Page.boink").?.app_dir);
    try std.testing.expectEqualStrings("routes/x/Page.boink", appOf("examples/app/routes/x/Page.boink").?.rel);
    try std.testing.expect(appOf("examples/app/Page.boink") == null);
}

test "routes: the stack form (NV4) on a mobile target, the one-page form elsewhere" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rels = &[_][]const u8{ "routes/Layout.boink", "routes/Page.boink", "routes/posts/Layout.boink", "routes/posts/[id=U64]/Page.boink" };
    for ([_]*const schemam.Schema{ &schemam.android, &schemam.ios }) |sc| {
        const t = try testScan(a, rels, .{ .schema = sc });
        try std.testing.expectEqual(@as(u32, 0), t.errors);
        const r = t.routes_boink;
        for ([_][]const u8{ "Model : { nav : Router.Nav, route : Route, stack : List(Entry), made : U64, layouts : Layouts }", "<stack>", "{#each stack as e (e.id)}", "<screen out:screen_exit>", "{#if is_shown(e, layouts)}", "{#match e.page}", "route={e.route} nav={e.nav}", "verdict = |m| verdict_of({ page: top(m).page, layouts: m.layouts })", "import mobile.MobileAnim" }) |x| {
            std.testing.expect(std.mem.indexOf(u8, r, x) != null) catch |e| {
                std.debug.print("{s}: no {s}\n", .{ sc.name, x });
                return e;
            };
        }
        // The root layout gets the top entry's route; no page reads the model's `route` or `nav`.
        if (std.mem.indexOf(u8, r, "<RoutesLayout bind:open={layouts.root.open} route={route} nav={nav}>") == null or std.mem.indexOf(u8, r, " route={route} nav={nav} bind:") != null) {
            std.debug.print("{s}\n", .{r});
            return error.TestUnexpectedResult;
        }
    }
    for ([_]*const schemam.Schema{ &schemam.html, &schemam.blitz, &schemam.macos, &schemam.dvui }) |sc| {
        const t = try testScan(a, rels, .{ .schema = sc });
        std.testing.expect(std.mem.indexOf(u8, t.routes_boink, "<stack>") == null and std.mem.indexOf(u8, t.routes_boink, "Entry") == null and std.mem.indexOf(u8, t.routes_boink, "{#if is_shown(model)}") != null) catch |e| {
            std.debug.print("{s}: {s}\n", .{ sc.name, t.routes_boink });
            return e;
        };
    }
}

test "routes: a page's `screen` gives each screen its `present` (NV8), only in the stack form" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sheet = "<script module lang=\"roc\">\nimport mobile.Mobile\nscreen : Mobile.Screen\nscreen = { present: Sheet }\n</script>\n<text>x</text>\n";
    const es = [_]Entry{
        .{ .rel = "routes/Page.boink", .text = "<text>x</text>\n" },
        .{ .rel = "routes/compose/Page.boink", .text = sheet },
        .{ .rel = "routes/posts/[id=U64]/Page.boink", .text = sheet },
    };
    for ([_]*const schemam.Schema{ &schemam.android, &schemam.ios }) |sc| {
        const t = try scan(a, &es, .{ .schema = sc });
        try std.testing.expectEqual(@as(u32, 0), t.errors);
        for ([_][]const u8{ "import mobile.Mobile\n", "present_of : Route -> Mobile.Present\n", "\t\tCompose => RoutesComposePage.screen.present\n", "\t\tPostsId(_) => RoutesPostsIdPage.screen.present\n", "\t\t_ => Push\n", "<screen out:screen_exit present={present_of(e.route)}>" }) |x| {
            std.testing.expect(std.mem.indexOf(u8, t.routes_boink, x) != null) catch |e| {
                std.debug.print("{s}: no {s} in\n{s}\n", .{ sc.name, x, t.routes_boink });
                return e;
            };
        }
    }
    // No page with `screen`: the text of NV4. Another target: no `present`.
    const plain = try scan(a, es[0..1], .{ .schema = &schemam.android });
    try std.testing.expect(std.mem.indexOf(u8, plain.routes_boink, "present") == null and std.mem.indexOf(u8, plain.routes_boink, "import mobile.Mobile\n") == null);
    for ([_]*const schemam.Schema{ &schemam.html, &schemam.blitz, &schemam.macos, &schemam.dvui }) |sc| {
        const t = try scan(a, &es, .{ .schema = sc });
        try std.testing.expect(std.mem.indexOf(u8, t.routes_boink, "present") == null);
    }
}

test "routes: the parent pages of a link (NV10), by path, groups left out" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rels = &[_][]const u8{
        "routes/(home)/Page.boink",                    "routes/(shop)/items/Page.boink",     "routes/(shop)/items/[id=U64]/Page.boink",
        "routes/(shop)/items/[id=U64]/edit/Page.boink", "routes/other/deep/er/Page.boink", "routes/about/Page.boink",
    };
    const t = try testScan(a, rels, .{ .schema = &schemam.android });
    try std.testing.expectEqual(@as(u32, 0), t.errors);
    const r = t.routes_boink;
    for ([_][]const u8{
        "\t\tIndex => []\n",
        "\t\tItems => [Index]\n",
        // Neither the parameters of the page nor of a page above it are read.
        "\t\tItemsId(_) => [Index, Items]\n",
        "\t\tItemsIdEdit(p) => [Index, Items, ItemsId({ id: p.id })]\n",
        // A directory with no page of its own is no entry of the stack.
        "\t\tOtherDeepEr => [Index]\n",
        "\t\tNotFound(_) => [Index]\n",
        "on={|e, ctx| linked!(e, ctx)}",
    }) |x| {
        std.testing.expect(std.mem.indexOf(u8, r, x) != null) catch |e| {
            std.debug.print("no {s} in\n{s}\n", .{ x, r });
            return e;
        };
    }
    const web = try testScan(a, rels, .{ .schema = &schemam.html });
    try std.testing.expect(std.mem.indexOf(u8, web.routes_boink, "parents") == null and std.mem.indexOf(u8, web.routes_boink, "linked!") == null);
}

test "routes: file variants (NV9): the file of the target, then mobile, then Page.boink" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rels = &[_][]const u8{
        "routes/Layout.mobile.boink",  "routes/Page.android.boink",     "routes/Page.boink",
        "routes/Page.ios.boink",       "routes/Page.mobile.boink",      "routes/a/Page.boink",
        "routes/a/Page.mobile.boink",  "routes/b/Page.mobile.boink",    "routes/b/Page.web.boink",
    };
    const Case = struct { sc: *const schemam.Schema, taken: []const []const u8 };
    for ([_]Case{
        .{ .sc = &schemam.android, .taken = &.{ "routes/Layout.mobile.boink", "routes/Page.android.boink", "routes/a/Page.mobile.boink", "routes/b/Page.mobile.boink" } },
        .{ .sc = &schemam.ios, .taken = &.{ "routes/Layout.mobile.boink", "routes/Page.ios.boink", "routes/a/Page.mobile.boink", "routes/b/Page.mobile.boink" } },
        .{ .sc = &schemam.html, .taken = &.{ "routes/Page.boink", "routes/a/Page.boink", "routes/b/Page.web.boink" } },
        .{ .sc = &schemam.blitz, .taken = &.{ "routes/Page.boink", "routes/a/Page.boink", "routes/b/Page.web.boink" } },
    }) |c| {
        const t = try testScan(a, rels, .{ .schema = c.sc });
        try std.testing.expectEqual(c.taken.len, t.files.len);
        for (c.taken, t.files) |want, f| try std.testing.expectEqualStrings(want, f.rel);
        // The module and the tags are of the path, so the Roc code of an app is one for all targets.
        try std.testing.expectEqualStrings("RoutesAPage", t.byRel(c.taken[c.taken.len - 2]).?.module);
        try std.testing.expect(std.mem.indexOf(u8, t.route_roc, "Route := [Index, A, B, NotFound(Str)]") != null);
    }
    // A layout with no file for the target is no layout there.
    const web = try testScan(a, rels, .{ .schema = &schemam.html });
    try std.testing.expect(std.mem.indexOf(u8, web.routes_boink, "RoutesLayout") == null);
    const droid = try testScan(a, rels, .{ .schema = &schemam.android });
    try std.testing.expect(std.mem.indexOf(u8, droid.routes_boink, "RoutesLayout") != null);
}

test "routes: file variants (NV9): no page for the target, a bad name, and no variant of macOS" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const only = &[_][]const u8{ "routes/[...p]/Page.boink", "routes/x/Page.ios.boink", "routes/x/Page.web.boink" };
    const none = try testScan(a, only, .{ .schema = &schemam.android });
    try std.testing.expectEqual(@as(u32, 1), none.errors);
    try std.testing.expectEqual(@as(usize, 1), none.messages.len);
    try std.testing.expectEqualStrings("ROUTE VARIANT", none.messages[0].title);
    try std.testing.expectEqualStrings("routes/x/Page.ios.boink", none.messages[0].rel);
    try std.testing.expectEqualStrings("`routes/x/` has a page for other targets, but none for `android`: add `Page.boink` (the page of each target with no file of its own) or `Page.android.boink` or `Page.mobile.boink`.", none.messages[0].body);
    const mac = try testScan(a, only, .{ .schema = &schemam.macos });
    try std.testing.expectEqualStrings("`routes/x/` has a page for other targets, but none for `macos`: add `Page.boink` (the page of each target with no file of its own).", mac.messages[0].body);
    for ([_]*const schemam.Schema{ &schemam.html, &schemam.ios }) |sc|
        try std.testing.expectEqual(@as(u32, 0), (try testScan(a, only, .{ .schema = sc })).errors);
    for ([_][]const u8{ "routes/Page.andriod.boink", "routes/Page.mobile.ios.boink", "routes/Layout.macos.boink" }) |bad| {
        const t = try testScan(a, &.{ "routes/Page.boink", bad }, .{});
        try std.testing.expectEqual(@as(u32, 1), t.errors);
        try std.testing.expect(std.mem.indexOf(u8, t.messages[0].body, "with the name `web`, `mobile`, `android` or `ios`") != null);
    }
}

test "routes: file variants (NV9): the target of the editor, and the files a build leaves out" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rels = &[_][]const u8{ "routes/Page.android.boink", "routes/Page.boink", "routes/a/Page.mobile.boink", "routes/a/Page.web.boink" };
    var es: std.ArrayList(Entry) = .empty;
    for (rels) |r| try es.append(a, .{ .rel = r, .text = "<p>x</p>\n" });
    const Case = struct { rel: []const u8, app: *const schemam.Schema, want: *const schemam.Schema };
    for ([_]Case{
        // The app's target while its build takes the file.
        .{ .rel = "routes/Page.boink", .app = &schemam.blitz, .want = &schemam.blitz },
        .{ .rel = "routes/Page.boink", .app = &schemam.ios, .want = &schemam.ios },
        .{ .rel = "routes/a/Page.mobile.boink", .app = &schemam.ios, .want = &schemam.ios },
        // Else a target that takes it.
        .{ .rel = "routes/Page.boink", .app = &schemam.android, .want = &schemam.html },
        .{ .rel = "routes/Page.android.boink", .app = &schemam.html, .want = &schemam.android },
        .{ .rel = "routes/a/Page.mobile.boink", .app = &schemam.html, .want = &schemam.android },
        .{ .rel = "routes/a/Page.web.boink", .app = &schemam.android, .want = &schemam.html },
    }) |c| try std.testing.expectEqualStrings(c.want.name, targetFor(es.items, c.rel, c.app).name);
    const t = try testScan(a, rels, .{ .schema = &schemam.android });
    try std.testing.expect(leftOut(&t, "routes/Page.boink"));
    try std.testing.expect(leftOut(&t, "routes/a/Page.web.boink"));
    try std.testing.expect(!leftOut(&t, "routes/Card.boink"));
    try std.testing.expect(!leftOut(&t, "routes/b/Page.boink"));
}

test "routes: the root layout's `tabs` gives each tab its own stack (NV11), only in the stack form" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const layout = "<script module lang=\"roc\">\nimport mobile.Mobile\nimport Route\ntabs : List(Mobile.Tab(Route))\ntabs = [{ route: Index, title: \"Home\", icon: { asset: \"home\", ios_symbol: \"house\" } }]\n</script>\n{@render children()}\n";
    const es = [_]Entry{
        .{ .rel = "routes/Layout.boink", .text = layout },
        .{ .rel = "routes/Page.boink", .text = "<text>x</text>\n" },
        .{ .rel = "routes/profile/Page.boink", .text = "<text>p</text>\n" },
    };
    for ([_]*const schemam.Schema{ &schemam.android, &schemam.ios }) |sc| {
        const t = try scan(a, &es, .{ .schema = sc });
        try std.testing.expectEqual(@as(u32, 0), t.errors);
        for ([_][]const u8{ "import mobile.Mobile\n", "TabStack : { n : U64, title : Str, icon : Mobile.Icon, stack : List(Entry) }\n", "Model : { nav : Router.Nav, route : Route, tab : U64, tabs : List(TabStack), made : U64, layouts : Layouts }\n", "tabs: RoutesLayout.tabs.map_with_index(|t, n| { n, title: t.title, icon: t.icon, stack: [] }), made: 0,", "ctx.port_send!(\"boink.nav\", Str.join_with([\"tabs\"].concat(RoutesLayout.tabs.map(|t| Route.href(t.route))), \"\\n\"))\n", "\t\ttab = n.tab\n\t\ttabs = n.tabs\n", "<tabs>\n", "{#each tabs as t (t.n)}\n", "<tab title={t.title} selected={t.n == tab}>\n", "{#each t.stack as e (e.id)}\n", "tab_event : Str -> Try(", "Ok(t) => selected(m, t.k, t.at, t.url)" }) |x| {
            std.testing.expect(std.mem.indexOf(u8, t.routes_boink, x) != null) catch |e| {
                std.debug.print("{s}: no {s} in\n{s}\n", .{ sc.name, x, t.routes_boink });
                return e;
            };
        }
        const ios = std.mem.indexOf(u8, t.routes_boink, "<image asset={t.icon.asset} ios-symbol={t.icon.ios_symbol} />") != null;
        try std.testing.expect(ios == (sc == &schemam.ios) and std.mem.indexOf(u8, t.routes_boink, "<image asset={t.icon.asset}") != null);
        try std.testing.expect(std.mem.indexOf(u8, t.routes_boink, "stack : List(Entry), made") == null);
    }
    // A root layout with no `tabs`: the text of NV4. Another target: no tabs.
    const plain = try scan(a, es[1..], .{ .schema = &schemam.android });
    try std.testing.expect(std.mem.indexOf(u8, plain.routes_boink, "tab") == null);
    for ([_]*const schemam.Schema{ &schemam.html, &schemam.blitz, &schemam.macos, &schemam.dvui }) |sc| {
        const t = try scan(a, &es, .{ .schema = sc });
        try std.testing.expect(std.mem.indexOf(u8, t.routes_boink, "<tabs>") == null and std.mem.indexOf(u8, t.routes_boink, "TabStack") == null and std.mem.indexOf(u8, t.routes_boink, "\"tabs\"") == null);
    }
}
