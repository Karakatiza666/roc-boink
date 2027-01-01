//! Plugins (PL1): the plugin table and the protocol between boink and a plugin.
//!
//! A plugin claims files by extension (`.md`) and transforms each claimed file into
//! `.boink` or `.roc` text with a map (srcmap.zig) from that text to the file. boink compiles
//! `.boink` text as a template, with the map as the upstream map (gen.zig `Options.upstream`),
//! so every map line, comment and message names the plugin's file. `.roc` text is a module as it
//! is. One plugin per extension.
//!
//! A plugin with `sources` also makes files and modules from the bytes of files that it does not
//! claim (plugin_emit.zig).
//!
//! The protocol (version 2) is one JSON object per line. A line with `"blobs":[LEN, ..]` has the
//! raw bytes of each blob after it, with nothing between them. A Roc plugin's runner and an Exe plugin speak
//! it over pipes; a plugin in boink gives the same replies in process (`Transformer`).
//!
//!   boink to plugin  {"op":"configure","boink":"0.x","schema":"html","host":"<target>","options":"..."}
//!   plugin to boink  {"ok":true,"plugins":[{"name":"upper","version":"0.1.0","claims":[".up"],"virtual":[],"folders":[],
//!                      "sources":{"folders":["art"],"extensions":[".glb"],"split":"folders"},
//!                      "tools":[{"name":"bc7","path":"tools/bc7","sha256":"..."}],"hooks":{"needs":true,"emit":true,"join":true}}]}
//!                    {"ok":false,"plugin":"upper","error":"..."}
//!   boink to plugin  {"op":"transform","plugin":"upper","file":"Post.up","text":"...","deps":[...]}
//!   plugin to boink  {"ok":true,"kind":"boink","text":"...","runs":"<map lines>","deps":["a.txt"],"diags":[]}
//!                    {"ok":false,"diags":[{"line":3,"col":5,"title":"...","text":"...","severity":"error","file":""}]}
//!   boink to plugin  {"op":"load","plugin":"routes","name":"Routes"}
//!   plugin to boink  the reply of `transform`
//!   boink to plugin  {"op":"update","plugin":"routes","paths":["Post.md"]}
//!   plugin to boink  {"ok":true,"modules":["Routes"]}
//!   boink to plugin  {"op":"needs","plugin":"art","name":"art/yard","files":["art/yard/a.glb"],"blobs":[9]} BYTES
//!   plugin to boink  {"ok":true,"ops":[{"tool":"bc7","args":["-q"]}],"blobs":[4]} BYTES     (the input of each op)
//!   boink to plugin  {"op":"emit", as `needs`, "blobs":[9,2]} BYTES     (the files, then the output of each op)
//!   plugin to boink  {"ok":true,"files":["yard.pack"],"modules":[{"name":"Yard","text":"..."}],"facts":"","diags":[],"blobs":[7]} BYTES
//!   boink to plugin  {"op":"join","plugin":"art","facts":[{"name":"art/yard","facts":""}]}
//!   plugin to boink  the reply of `emit`
//!   boink to plugin  {"op":"finish"}

const std = @import("std");
const macappm = @import("macapp.zig");
const foldersm = @import("folders.zig");
const plugin_pathm = @import("plugin_path.zig");

pub const Kind = enum { roc, exe, builtin };

/// A plugin after `configure`: its name and version, and the files it owns.
pub const Entry = struct {
    name: []const u8,
    version: []const u8 = "",
    kind: Kind = .builtin,
    /// Extensions with the dot (`.md`).
    claims: []const []const u8 = &.{},
    /// Modules with no file (`Routes`); `load` gives their text (a later step).
    virtual: []const []const u8 = &.{},
    /// Directories of the app where the claims hold too, with their subdirectories (folders.zig).
    folders: []const []const u8 = &.{},
    /// The files that `emit` gets. No folders: the plugin has no `emit`.
    sources: Sources = .{},
    /// The programs that `needs` can name.
    tools: []const Tool = &.{},
    /// What the plugin's code is, for the transform cache (design 6): the runner key of a
    /// Roc plugin, the `sha256` and the options of an Exe plugin.
    ident: []const u8 = "",
    /// The runner of a Roc plugin, which has the encoders (`PackRequest`).
    runner: []const u8 = "",
};

/// The files that `emit` gets, and how they are split into batches (packages/plugin/BoinkPlugin.roc
/// `Sources`).
pub const Sources = struct {
    folders: []const []const u8 = &.{},
    extensions: []const []const u8 = &.{},
    /// `whole`, `folders` or `files`; "" when there are no sources.
    split: []const u8 = "",
};

pub const Split = enum { whole, folders, files };

/// A program with its pin. `path` is from the app directory.
pub const Tool = struct { name: []const u8, path: []const u8, sha256: []const u8 };

/// Whether `x` is a dot and a name, as `.md`.
fn isExtension(x: []const u8) bool {
    return x.len >= 2 and x[0] == '.' and std.mem.indexOfAny(u8, x[1..], "./\\ ") == null;
}

/// Whether a plugin can make a module of this name: a capital letter, then letters and digits.
pub fn isModuleName(name: []const u8) bool {
    if (name.len == 0 or !std.ascii.isUpper(name[0])) return false;
    for (name) |c| if (!std.ascii.isAlphanumeric(c)) return false;
    return true;
}

/// The extensions boink owns itself: no plugin claims them.
const own = [_][]const u8{ ".boink", ".roc", ".map", ".js", ".ts" };

/// The plugins of an app, in the order of its list.
pub const Table = struct {
    entries: std.ArrayList(Entry) = .empty,

    /// Add a plugin; a message when it cannot be added (the run fails with it): a second
    /// plugin of the same name, a name that is no directory name, an extension that is not `.name`, one that boink owns, or one
    /// that an earlier plugin claims (version 1: one plugin per extension).
    pub fn add(t: *Table, a: std.mem.Allocator, e: Entry) !?[]const u8 {
        if (plugin_pathm.nameProblem(e.name)) |why|
            return try std.fmt.allocPrint(a, "A plugin is named `{s}`. That name {s}. boink makes a directory with the name of a plugin in `.boink/<app>/plugins/`.", .{ e.name, why });
        for (t.entries.items) |o| if (std.mem.eql(u8, o.name, e.name))
            return try std.fmt.allocPrint(a, "Two plugins are named `{s}`. Give each plugin of the list its own name.", .{e.name});
        for (e.claims, 0..) |x, k| {
            if (!isExtension(x))
                return try std.fmt.allocPrint(a, "The plugin `{s}` claims `{s}`. A claim is an extension: a dot and a name, as `.md`.", .{ e.name, x });
            for (own) |b| if (std.mem.eql(u8, x, b))
                return try std.fmt.allocPrint(a, "The plugin `{s}` claims `{s}`. boink reads `{s}` files itself; a plugin cannot claim them.", .{ e.name, x, x });
            for (e.claims[0..k]) |y| if (std.mem.eql(u8, x, y))
                return try std.fmt.allocPrint(a, "The plugin `{s}` claims `{s}` two times.", .{ e.name, x });
            for (t.entries.items) |o| for (o.claims) |y| if (std.mem.eql(u8, x, y))
                return try std.fmt.allocPrint(a, "The plugins `{s}` and `{s}` both claim `{s}`. One plugin owns an extension: remove the claim from one of them.", .{ o.name, e.name, x });
        }
        for (e.folders, 0..) |f, k| {
            if (foldersm.problem(f)) |why|
                return try std.fmt.allocPrint(a, "The plugin `{s}` names the folder `{s}`, which {s}. Give a directory of the app, as `content`.", .{ e.name, f, why });
            for (e.folders[0..k]) |o| if (std.mem.eql(u8, o, f) or foldersm.within(o, f) != null or foldersm.within(f, o) != null)
                return try std.fmt.allocPrint(a, "The plugin `{s}` names the folders `{s}` and `{s}`, and one is in the other. A file would have two module names.", .{ e.name, o, f });
        }
        if (try sourcesProblem(a, e)) |msg| return msg;
        try t.entries.append(a, e);
        return null;
    }

    /// A message when the `sources` or the `tools` of a plugin cannot be used. Two plugins may
    /// read the same files.
    fn sourcesProblem(a: std.mem.Allocator, e: Entry) !?[]const u8 {
        for (e.tools, 0..) |tool, k| for (e.tools[0..k]) |o| if (std.mem.eql(u8, o.name, tool.name))
            return try std.fmt.allocPrint(a, "The plugin `{s}` has two tools with the name `{s}`. Give each its own name.", .{ e.name, tool.name });
        const s = e.sources;
        if (s.split.len == 0) return null;
        if (std.meta.stringToEnum(Split, s.split) == null)
            return try std.fmt.allocPrint(a, "The plugin `{s}` has the split `{s}` in its `sources`. A split is `whole`, `folders` or `files`.", .{ e.name, s.split });
        if (s.folders.len == 0 or s.extensions.len == 0)
            return try std.fmt.allocPrint(a, "The `sources` of the plugin `{s}` need a folder and an extension.", .{e.name});
        for (s.extensions) |x| if (!isExtension(x))
            return try std.fmt.allocPrint(a, "The plugin `{s}` has `{s}` in the extensions of its `sources`. An extension is a dot and a name, as `.glb`.", .{ e.name, x });
        for (s.folders, 0..) |f, k| {
            if (foldersm.sourcesProblem(f)) |why|
                return try std.fmt.allocPrint(a, "The plugin `{s}` names the source folder `{s}`, which {s}. Give a directory of the app, as `art`, or `.` for the app directory.", .{ e.name, f, why });
            for (s.folders[0..k]) |o| if (std.mem.eql(u8, o, f) or foldersm.within(o, f) != null or foldersm.within(f, o) != null)
                return try std.fmt.allocPrint(a, "The plugin `{s}` names the source folders `{s}` and `{s}`, and one is in the other.", .{ e.name, o, f });
        }
        return null;
    }

    /// The plugin that claims `file` by its extension; none for a README (`isReadme`) and none
    /// for a hidden file.
    pub fn claimant(t: *const Table, file: []const u8) ?*const Entry {
        // A hidden file is claimed by no plugin, as in a plugin folder.
        if (isReadme(file) or std.mem.startsWith(u8, std.fs.path.basename(file), ".")) return null;
        const ext = std.fs.path.extension(file);
        if (ext.len < 2) return null;
        for (t.entries.items) |*e| for (e.claims) |x| if (std.mem.eql(u8, x, ext)) return e;
        return null;
    }
};

/// `README.md`, `readme.markdown`: the text about a directory, never a component, whatever
/// extensions the plugins claim.
pub fn isReadme(file: []const u8) bool {
    return std.ascii.eqlIgnoreCase(std.fs.path.stem(file), "readme");
}

// ---- protocol messages ----

pub const Dep = struct { path: []const u8, text: []const u8 };

/// A file as boink gives it to `transform`: its name, its bytes, and the bytes of the
/// files the last run of the plugin named as its dependencies.
pub const Input = struct { file: []const u8, text: []const u8, deps: []const Dep = &.{} };

pub const Diag = struct {
    line: u32 = 1,
    col: u32 = 1,
    title: []const u8 = "",
    text: []const u8 = "",
    severity: enum { @"error", warning } = .@"error",
    /// A path from the app directory; "": the claimed file.
    file: []const u8 = "",
};

/// The hooks for batches of files that a plugin has.
pub const Hooks = struct { needs: bool = false, emit: bool = false, join: bool = false };

pub const Info = struct {
    name: []const u8,
    version: []const u8 = "",
    /// `roc`, `builtin` or `exe` (the kind of `Build.roc`'s entry).
    kind: []const u8 = "roc",
    claims: []const []const u8 = &.{},
    virtual: []const []const u8 = &.{},
    folders: []const []const u8 = &.{},
    sources: Sources = .{},
    tools: []const Tool = &.{},
    hooks: Hooks = .{},
    /// An `Exe` entry: its file (from the app directory), its pinned `sha256` (hex), and its
    /// options as a JSON object (text) for its own `configure`.
    path: []const u8 = "",
    sha256: []const u8 = "",
    options: []const u8 = "",
};

/// The reply to `configure`.
pub const Configured = struct {
    ok: bool,
    plugins: []const Info = &.{},
    /// The requests that the runner knows, of those that not each version has.
    ops: []const []const u8 = &.{},
    plugin: ?[]const u8 = null,
    @"error": ?[]const u8 = null,
};

/// The reply to `transform` (and `load`). `diags`: the errors, or the warnings of a good reply. `runs` is the map as text (srcmap.zig).
pub const Transformed = struct {
    ok: bool,
    kind: []const u8 = "boink",
    text: []const u8 = "",
    runs: []const u8 = "",
    deps: []const []const u8 = &.{},
    diags: []const Diag = &.{},
    data: Data = .{},
};

/// `BoinkPlugin.Data`. No name: the module has none.
pub const Data = struct {
    name: []const u8 = "",
    file: []const u8 = "",
    program: []const u8 = "",
    key: []const u8 = "",
    quick: Quick = .{},
    items: Items = .{},
    names: []const u8 = "",

    /// No file: a change needs a run of `program`.
    pub const Quick = struct {
        file: []const u8 = "",
        text: []const u8 = "",
        key: []const u8 = "",
    };

    /// `BoinkPlugin.Items`. No piece: only `program` gives the value.
    pub const Items = struct {
        program: []const u8 = "",
        spans_word: []const u8 = "",
        line_name: []const u8 = "",
        pieces: []const Piece = &.{},

        pub const Piece = struct {
            kind: enum { always, part, item } = .always,
            text: []const u8 = "",
            needs: []const u32 = &.{},
            line: u32 = 0,
            end: u32 = 0,
        };
    };
};

pub const ConfigureRequest = struct {
    op: []const u8 = "configure",
    boink: []const u8,
    schema: []const u8,
    /// The Roc target of this system (roc_target.zig).
    host: []const u8 = "",
    /// A build of `boink dev`.
    dev: bool = false,
    options: []const u8 = "",
};

pub const TransformRequest = struct {
    op: []const u8 = "transform",
    plugin: []const u8,
    file: []const u8,
    text: []const u8,
    deps: []const Dep = &.{},
};

/// `load` of a virtual module (`Routes`): the reply is a `Transformed`.
pub const LoadRequest = struct {
    op: []const u8 = "load",
    plugin: []const u8,
    name: []const u8,
};

/// `update` with the changed paths (from the app directory); the reply names the modules to
/// make again with no cache (claimed file names or virtual module names).
pub const UpdateRequest = struct {
    op: []const u8 = "update",
    plugin: []const u8,
    paths: []const []const u8,
};

pub const Updated = struct { ok: bool, modules: []const []const u8 = &.{} };

/// A file as bytes: a source file (from the app directory), or one that a plugin made (from the
/// asset directory).
pub const File = struct { path: []const u8, bytes: []const u8 };

/// The source files of one `needs` and `emit`, sorted by path.
pub const Batch = struct { name: []const u8, files: []const File };

/// `needs` and `emit`.
pub const BatchRequest = struct {
    op: []const u8,
    plugin: []const u8,
    name: []const u8,
    files: []const []const u8,
    blobs: []const usize,
};

/// One run of a tool, its input aside.
pub const Op = struct { tool: []const u8, args: []const []const u8 = &.{} };

/// The reply to `needs`. The blobs are the inputs of the ops.
pub const Needed = struct { ok: bool, ops: []const Op = &.{}, diags: []const Diag = &.{} };

/// The tool that each plugin has with no entry in its `tools`: the encoders of asset packs in the host of
/// the runner (hostlib/pack/tool.zig).
pub const pack_tool = "boink-pack";

/// The other one: the encoder of sounds, a program that boink finds or downloads (sound_tool.zig).
pub const sound_tool = "boink-sound";

/// A run of an encoder. The host looks for `op` at the start of the line. The input is the one blob, and
/// so is the output.
pub const PackRequest = struct { op: []const u8 = "pack", args: []const []const u8, blobs: [1]usize };

pub const Module = struct { name: []const u8, text: []const u8 };

/// `BoinkPlugin.Value`.
pub const Value = struct {
    module: []const u8 = "",
    name: []const u8 = "",
    file: []const u8 = "",
    schema: u64 = 0,
    key: []const u8 = "",
    /// A text of the app that says that it takes `file`, or empty.
    taken: []const u8 = "",
    /// The file for the running app: `schema`, then the bytes of the plugin. Not in a reply, whose blobs have them.
    contents: []const u8 = "",
};

/// What `join` gets of a batch.
pub const Facts = struct { name: []const u8, facts: []const u8 };

pub const JoinRequest = struct { op: []const u8 = "join", plugin: []const u8, facts: []const Facts };

/// The reply to `emit` and `join`. The blobs are the bytes of the files, then those of the values.
pub const Emitted = struct {
    ok: bool,
    files: []const []const u8 = &.{},
    modules: []const Module = &.{},
    values: []const Value = &.{},
    facts: []const u8 = "",
    diags: []const Diag = &.{},
};

/// The part of a line that says which raw bytes follow it.
pub const Blobs = struct { blobs: []const usize = &.{} };

/// A reply of a hook with its blobs.
pub fn WithBlobs(comptime T: type) type {
    return struct { reply: T, blobs: []const []const u8 };
}

/// `web` (RT16a): what the app's `Build.roc` says a web build writes.
pub const WebRequest = struct { op: []const u8 = "web" };

/// The reply to `web`: the parts of the `Web` value as text (packages/plugin/Web.roc `parts`).
pub const WebReply = struct {
    ok: bool,
    shape: []const u8 = "site",
    path: []const u8 = "dist",
    base: []const u8 = "/",
    urls: []const u8 = "path",
    exports: bool = false,
    origin: []const u8 = "",
};

/// What a web build writes (the `web` field of `Build.roc`'s `Build`): the default of an app
/// with no `Build.roc` or no `web` field is a site in `dist` at base `/` with Path URLs.
pub const Web = struct {
    shape: enum { site, single } = .site,
    /// The output, relative to the app directory: a directory (`site`) or a file (`single`).
    path: []const u8 = "dist",
    /// The URL path the app is served under: `/`, or `/docs` (no trailing `/`).
    base: []const u8 = "/",
    urls: enum { path, hash } = .path,
    /// `.export`: `boink build` renders the pages into their files (export.zig).
    exports: bool = false,
    /// The `origin` of `.export` (`https://me.github.io`), "" when it has none.
    origin: []const u8 = "",
};

/// The `Web` of a `web` reply; null when `shape` or `urls` is a word it does not know.
pub fn webOf(r: WebReply) ?Web {
    return .{
        .shape = if (std.mem.eql(u8, r.shape, "site")) .site else if (std.mem.eql(u8, r.shape, "single")) .single else return null,
        .path = r.path,
        .base = r.base,
        .urls = if (std.mem.eql(u8, r.urls, "path")) .path else if (std.mem.eql(u8, r.urls, "hash")) .hash else return null,
        .exports = r.exports,
        .origin = r.origin,
    };
}

/// `server`: the server program in the app's `Build.roc`.
pub const server_op = "server";

/// The reply to `server` (packages/plugin/Server.roc `parts`): `file` is "" when there is none,
/// and `paths` counts only when `all` is false.
pub const ServerReply = struct {
    ok: bool,
    file: []const u8 = "",
    all: bool = true,
    paths: []const []const u8 = &.{},
    env: []const EnvVar = &.{},
    output: []const u8 = "",
};

pub const EnvVar = struct { name: []const u8, value: []const u8 };

/// `apps`: the app files of a project (the `apps` of `Build.roc`).
pub const apps_op = "apps";

pub const AppsReply = struct { ok: bool, apps: []const []const u8 = &.{} };

/// `macos`: the data of the `.app` of a macOS app (the `macos` of `Build.roc`).
pub const macos_op = "macos";

/// The reply to `macos` (packages/plugin/MacBundle.roc `parts`): `texts` has the text values that
/// `Build.roc` sets.
pub const MacosReply = struct {
    ok: bool,
    texts: []const struct { key: []const u8, value: []const u8 } = &.{},
    documents: []const macappm.DocumentType = &.{},
    plain_http: []const []const u8 = &.{},
    dock_icon: bool = true,
    sandboxed: bool = false,
    entitlements: []const macappm.Entitlement = &.{},
};

/// The directories of an app that a web build must not write into.
const web_reserved = [_][]const u8{ ".boink", "www", "routes" };

/// The entry of `web_reserved` that `dir` is, else null.
pub fn reservedDir(dir: []const u8) ?[]const u8 {
    for (web_reserved) |r| if (std.mem.eql(u8, dir, r)) return r;
    return null;
}

pub const PathStack = [64][]const u8;

/// A path that must name something inside the app directory: its names with no `.` and `..`
/// (at least one, in `stack`), or why it is not such a path.
pub fn insidePath(path: []const u8, stack: *PathStack) union(enum) { why: []const u8, parts: []const []const u8 } {
    if (path.len == 0) return .{ .why = "is empty" };
    if (path[0] == '/' or path[0] == '\\' or (path.len > 1 and path[1] == ':')) return .{ .why = "is not relative to the app directory" };
    var n: usize = 0;
    var parts = std.mem.tokenizeAny(u8, path, "/\\");
    while (parts.next()) |p| {
        if (std.mem.eql(u8, p, ".")) continue;
        if (std.mem.eql(u8, p, "..")) {
            // A `..` with no name left climbs out.
            if (n == 0) return .{ .why = "is outside the app directory" };
            n -= 1;
            continue;
        }
        if (n == stack.len) return .{ .why = "is nested too deep" };
        stack[n] = p;
        n += 1;
    }
    if (n == 0) return .{ .why = "is the app directory itself" };
    return .{ .parts = stack[0..n] };
}

/// A message (title `WEB PATH`) when the output path of a `Web` cannot be used: empty, or
/// absolute, or not inside the app directory (a `..` that climbs out of it), or the app
/// directory itself, or inside `.boink`, `www` or `routes`; null when it is fine. The text
/// is the whole message, ready for `Diag.report`.
pub fn webPathProblem(a: std.mem.Allocator, path: []const u8) !?[]const u8 {
    var stack: PathStack = undefined;
    const why: []const u8 = switch (insidePath(path, &stack)) {
        .why => |w| w,
        .parts => |parts| if (reservedDir(parts[0])) |r|
            try std.fmt.allocPrint(a, "is inside `{s}`, which boink uses for something else", .{r})
        else
            return null,
    };
    return try std.fmt.allocPrint(a, "The output path `{s}` of `Web` {s}. Give a directory (or file) name inside the app directory, such as `dist`; `.boink`, `www` and `routes` belong to boink and the app.", .{ path, why });
}

/// A message (title `WEB BASE`) when the base of a `Web` is not a URL path to serve under:
/// it must start with `/`, have no `?`, `#` or `..` segment, and end with no `/` unless it
/// is `/` itself; null when it is fine.
pub fn webBaseProblem(a: std.mem.Allocator, base: []const u8) !?[]const u8 {
    const why: []const u8 = blk: {
        if (base.len == 0 or base[0] != '/') break :blk "does not start with `/`";
        if (std.mem.indexOfAny(u8, base, "?#") != null) break :blk "has a `?` or a `#`";
        var parts = std.mem.splitScalar(u8, base, '/');
        while (parts.next()) |p| if (std.mem.eql(u8, p, "..")) break :blk "has a `..` segment";
        if (base.len > 1 and base[base.len - 1] == '/') break :blk "ends with `/`";
        break :blk "";
    };
    if (why.len == 0) return null;
    return try std.fmt.allocPrint(a, "The base `{s}` of `Web` {s}. A base is the URL path the app is served under, as `/docs` (or `/` for the root of the host), with no `/` at its end.", .{ base, why });
}

/// A message (title `WEB ORIGIN`) when the `origin` of `.export` is not the scheme and the host
/// of a site alone, such as `https://me.github.io`; null when it is fine, or "" for none.
pub fn webOriginProblem(a: std.mem.Allocator, origin: []const u8) !?[]const u8 {
    if (origin.len == 0) return null;
    const why: []const u8 = blk: {
        const host = for ([_][]const u8{ "https://", "http://" }) |scheme| {
            if (std.mem.startsWith(u8, origin, scheme)) break origin[scheme.len..];
        } else break :blk "does not start with `https://` or `http://`";
        if (std.mem.indexOfAny(u8, host, "?#") != null) break :blk "has a `?` or a `#`";
        if (std.mem.indexOfScalar(u8, host, '/')) |k| break :blk if (k + 1 == host.len) "ends with `/`" else "has a path (the path of the site is its `.base(...)`)";
        if (host.len == 0 or host[0] == ':') break :blk "has no host";
        for (host) |c| if (c <= ' ' or c == 0x7f or std.mem.indexOfScalar(u8, "\"<>\\@", c) != null) break :blk "has a character that a host cannot have";
        break :blk "";
    };
    if (why.len == 0) return null;
    return try std.fmt.allocPrint(a, "The origin `{s}` of `.export` {s}. An origin is where the site is, as `https://me.github.io`, with no path and no `/` at its end.", .{ origin, why });
}

test "web: the origin" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "", "https://me.github.io", "http://localhost:8080", "https://bücher.de", "http://[::1]:80" }) |good|
        try std.testing.expect(try webOriginProblem(a, good) == null);
    for ([_][]const u8{ "me.github.io", "//me.github.io", "ftp://a.b", "https://", "https://:80", "https://a.b/", "https://a.b/docs", "https://a.b?q", "https://a.b#x", "https://a b", "https://u@a.b" }) |bad|
        try std.testing.expect(try webOriginProblem(a, bad) != null);
}

test "web: the reply, the path and the base" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const w = webOf(try decode(WebReply, a, "{\"base\":\"/docs\",\"ok\":true,\"path\":\"out\",\"shape\":\"single\",\"urls\":\"hash\"}")).?;
    try std.testing.expect(w.shape == .single and w.urls == .hash);
    try std.testing.expectEqualStrings("/docs", w.base);
    try std.testing.expect(!w.exports);
    const x = webOf(try decode(WebReply, a, "{\"exports\":true,\"ok\":true,\"origin\":\"https://a.b\"}")).?;
    try std.testing.expect(x.exports and x.shape == .site);
    try std.testing.expectEqualStrings("https://a.b", x.origin);
    try std.testing.expect(webOf(.{ .ok = true, .shape = "tree" }) == null);
    try std.testing.expect(try webPathProblem(a, "dist") == null);
    try std.testing.expect(try webPathProblem(a, "out/site") == null);
    try std.testing.expect(try webPathProblem(a, "./dist/") == null);
    try std.testing.expect(try webPathProblem(a, "a/../dist") == null);
    for ([_][]const u8{ "", ".", "/abs", "../x", "a/../../x", ".boink", ".boink/x", "www", "www/out", "routes", "a/../www" }) |bad|
        try std.testing.expect(try webPathProblem(a, bad) != null);
    try std.testing.expect(try webBaseProblem(a, "/") == null);
    try std.testing.expect(try webBaseProblem(a, "/docs/v1") == null);
    for ([_][]const u8{ "", "docs", "/docs/", "/a?b", "/a#b", "/a/../b", "/.." }) |bad|
        try std.testing.expect(try webBaseProblem(a, bad) != null);
}

/// One request as a protocol line (with its newline).
pub fn encode(a: std.mem.Allocator, msg: anytype) ![]u8 {
    const s = try std.json.Stringify.valueAlloc(a, msg, .{});
    defer a.free(s);
    return std.mem.concat(a, u8, &.{ s, "\n" });
}

/// One reply line; error.BadReply when it is not a reply of type `T`.
pub fn decode(comptime T: type, a: std.mem.Allocator, line: []const u8) !T {
    return std.json.parseFromSliceLeaky(T, a, line, .{ .ignore_unknown_fields = true, .allocate = .alloc_always }) catch return error.BadReply;
}

/// A plugin that boink calls in process: a built-in, or a test's plugin. A runner or an
/// Exe plugin is a `Transformer` too, whose `transform` writes a request line and reads
/// the reply (a later step).
pub const Transformer = struct {
    entry: Entry,
    ctx: *anyopaque,
    transform: *const fn (ctx: *anyopaque, a: std.mem.Allocator, in: Input) anyerror!Transformed,
    /// The text of a virtual module (`Entry.virtual`); null: the plugin has none.
    load: ?*const fn (ctx: *anyopaque, a: std.mem.Allocator, name: []const u8) anyerror!Transformed = null,
    /// The modules to make again for the changed paths; null: none beyond the changed files.
    update: ?*const fn (ctx: *anyopaque, a: std.mem.Allocator, paths: []const []const u8) anyerror![]const []const u8 = null,
    /// The hooks for batches (plugin_emit.zig). Their replies have a blob for each op and file.
    needs: ?*const fn (ctx: *anyopaque, a: std.mem.Allocator, batch: Batch) anyerror!WithBlobs(Needed) = null,
    emit: ?*const fn (ctx: *anyopaque, a: std.mem.Allocator, batch: Batch, results: []const []const u8) anyerror!WithBlobs(Emitted) = null,
    join: ?*const fn (ctx: *anyopaque, a: std.mem.Allocator, facts: []const Facts) anyerror!WithBlobs(Emitted) = null,
};

test "table: claims, one plugin per extension, boink's own extensions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var t: Table = .{};
    try std.testing.expect(try t.add(a, .{ .name = "md", .claims = &.{ ".md", ".markdown" } }) == null);
    try std.testing.expect(try t.add(a, .{ .name = "upper", .claims = &.{".up"} }) == null);
    try std.testing.expectEqualStrings("md", t.claimant("Post.md").?.name);
    try std.testing.expectEqualStrings("md", t.claimant("dir/a.b/Post.markdown").?.name);
    try std.testing.expectEqualStrings("upper", t.claimant("X.up").?.name);
    try std.testing.expect(t.claimant("Post.boink") == null);
    try std.testing.expect(t.claimant("README") == null);
    try std.testing.expect(t.claimant(".Post.md") == null);
    try std.testing.expect(t.claimant("dir/.#Post.md") == null);
    try std.testing.expect(t.claimant("README.md") == null);
    try std.testing.expect(t.claimant("docs/readme.markdown") == null);
    try std.testing.expectEqualStrings("md", t.claimant("ReadmeFirst.md").?.name);
    try std.testing.expect(t.claimant("Post.md.bak") == null);
    const second = (try t.add(a, .{ .name = "md2", .claims = &.{".md"} })).?;
    try std.testing.expect(std.mem.indexOf(u8, second, "`md` and `md2` both claim `.md`") != null);
    try std.testing.expect(std.mem.indexOf(u8, (try t.add(a, .{ .name = "md" })).?, "Two plugins are named `md`") != null);
    for ([_][]const u8{ ".boink", ".js", ".ts" }) |x| try std.testing.expect(std.mem.indexOf(u8, (try t.add(a, .{ .name = "b", .claims = &.{x} })).?, try std.fmt.allocPrint(a, "boink reads `{s}` files itself", .{x})) != null);
    try std.testing.expect(std.mem.indexOf(u8, (try t.add(a, .{ .name = "c", .claims = &.{"md"} })).?, "A claim is an extension") != null);
    try std.testing.expect(std.mem.indexOf(u8, (try t.add(a, .{ .name = "d", .claims = &.{".a.b"} })).?, "A claim is an extension") != null);
    try std.testing.expect(std.mem.indexOf(u8, (try t.add(a, .{ .name = "e", .claims = &.{ ".x", ".x" } })).?, "two times") != null);
    for ([_][]const []const u8{ &.{"../x"}, &.{"/x"}, &.{""}, &.{"www"}, &.{ "content", "content" }, &.{ "content/a", "content" } }) |bad|
        try std.testing.expect(std.mem.indexOf(u8, (try t.add(a, .{ .name = "f", .folders = bad })).?, "The plugin `f` names the folder") != null);
    for ([_][]const u8{ "", "..", "../../x", "a/b" }) |bad|
        try std.testing.expect(std.mem.indexOf(u8, (try t.add(a, .{ .name = bad })).?, "boink makes a directory") != null);
    const good: Sources = .{ .folders = &.{"art"}, .extensions = &.{ ".glb", ".png" }, .split = "folders" };
    for ([_]Sources{
        .{ .folders = &.{"art"}, .extensions = &.{".glb"}, .split = "each" },
        .{ .folders = &.{}, .extensions = &.{".glb"}, .split = "whole" },
        .{ .folders = &.{"art"}, .extensions = &.{}, .split = "whole" },
        .{ .folders = &.{"art"}, .extensions = &.{"glb"}, .split = "whole" },
        .{ .folders = &.{"../art"}, .extensions = &.{".glb"}, .split = "whole" },
        .{ .folders = &.{ "art", "art/yard" }, .extensions = &.{".glb"}, .split = "whole" },
    }) |bad| try std.testing.expect(std.mem.indexOf(u8, (try t.add(a, .{ .name = "g", .sources = bad })).?, "plugin `g`") != null);
    const tool: Tool = .{ .name = "x", .path = "x", .sha256 = "" };
    try std.testing.expect(std.mem.indexOf(u8, (try t.add(a, .{ .name = "g", .tools = &.{ tool, tool } })).?, "two tools") != null);
    // A refused plugin is not in the table.
    try std.testing.expectEqual(@as(usize, 2), t.entries.items.len);
    // Two plugins may read the same files.
    try std.testing.expect(try t.add(a, .{ .name = "g", .sources = good }) == null);
    try std.testing.expect(try t.add(a, .{ .name = "h", .sources = good }) == null);
    try std.testing.expect(try t.add(a, .{ .name = "f", .folders = &.{ "content", "contents" } }) == null);
    try std.testing.expect(try t.add(a, .{ .name = "l", .sources = .{ .folders = &.{"."}, .extensions = &.{".roc"}, .split = "whole" } }) == null);
    // The app directory can stand beside a folder in it, but not twice.
    try std.testing.expect(try t.add(a, .{ .name = "s", .sources = .{ .folders = &.{ "scenery", "." }, .extensions = &.{".toml"}, .split = "whole" } }) == null);
    try std.testing.expect(try t.add(a, .{ .name = "d", .sources = .{ .folders = &.{ ".", "." }, .extensions = &.{".toml"}, .split = "whole" } }) != null);
}

test "protocol: requests as lines, replies from lines" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings(
        "{\"op\":\"configure\",\"boink\":\"0.20.0\",\"schema\":\"html\",\"host\":\"\",\"dev\":false,\"options\":\"\"}\n",
        try encode(a, ConfigureRequest{ .boink = "0.20.0", .schema = "html" }),
    );
    try std.testing.expectEqualStrings(
        "{\"op\":\"transform\",\"plugin\":\"upper\",\"file\":\"Post.up\",\"text\":\"a\\n\\\"b\\\"\",\"deps\":[{\"path\":\"s.txt\",\"text\":\"x\"}]}\n",
        try encode(a, TransformRequest{ .plugin = "upper", .file = "Post.up", .text = "a\n\"b\"", .deps = &.{.{ .path = "s.txt", .text = "x" }} }),
    );
    const c = try decode(Configured, a, "{\"ok\":true,\"plugins\":[{\"name\":\"upper\",\"version\":\"0.1.0\",\"claims\":[\".up\"],\"virtual\":[]}]}");
    try std.testing.expect(c.ok);
    try std.testing.expectEqualStrings(".up", c.plugins[0].claims[0]);
    const ce = try decode(Configured, a, "{\"ok\":false,\"plugin\":\"upper\",\"error\":\"`prefix` is empty\"}");
    try std.testing.expect(!ce.ok);
    try std.testing.expectEqualStrings("`prefix` is empty", ce.@"error".?);
    const t = try decode(Transformed, a, "{\"ok\":true,\"kind\":\"boink\",\"text\":\"<p>x</p>\",\"runs\":\"# source Post.up\\n1 1 1 1 8\\n\",\"deps\":[\"s.txt\"],\"extra\":1}");
    try std.testing.expectEqualStrings("<p>x</p>", t.text);
    try std.testing.expectEqualStrings("s.txt", t.deps[0]);
    const td = try decode(Transformed, a, "{\"ok\":false,\"diags\":[{\"line\":3,\"col\":5,\"title\":\"EMPTY\",\"text\":\"empty\"}]}");
    try std.testing.expectEqual(@as(u32, 5), td.diags[0].col);
    // A plugin of protocol 1 gives neither a severity nor a file.
    try std.testing.expect(td.diags[0].severity == .@"error" and td.diags[0].file.len == 0);
    const tw = try decode(Transformed, a, "{\"ok\":true,\"diags\":[{\"title\":\"T\",\"text\":\"x\",\"severity\":\"warning\",\"file\":\"a.txt\"}]}");
    try std.testing.expect(tw.diags[0].severity == .warning);
    try std.testing.expectError(error.BadReply, decode(Transformed, a, "{\"text\":1}"));
    try std.testing.expectError(error.BadReply, decode(Transformed, a, "not json"));
}
