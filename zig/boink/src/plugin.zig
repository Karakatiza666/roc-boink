//! Plugins (PL1): the plugin table and the protocol between boink and a plugin.
//!
//! A plugin claims files by extension (`.md`) and transforms each claimed file into
//! `.boink` text with a map (srcmap.zig) from that text to the file. boink then compiles
//! the text as a template, with the map as the upstream map (gen.zig `Options.upstream`),
//! so every map line, comment and message names the plugin's file. Version 1: one plugin
//! per extension, and `.boink` output only (no `.roc` output).
//!
//! The protocol is one JSON object per line. A Roc plugin's runner and an Exe plugin speak
//! it over pipes; a plugin in boink gives the same replies in process (`Transformer`).
//!
//!   boink to plugin  {"op":"configure","boink":"0.x","schema":"html","options":"..."}
//!   plugin to boink  {"ok":true,"plugins":[{"name":"upper","version":"0.1.0","claims":[".up"],"virtual":[]}]}
//!                    {"ok":false,"plugin":"upper","error":"..."}
//!   boink to plugin  {"op":"transform","plugin":"upper","file":"Post.up","text":"...","deps":[...]}
//!   plugin to boink  {"ok":true,"kind":"boink","text":"...","runs":"<map lines>","deps":["a.txt"]}
//!                    {"ok":false,"diags":[{"line":3,"col":5,"title":"...","text":"..."}]}
//!   boink to plugin  {"op":"load","plugin":"routes","name":"Routes"}
//!   plugin to boink  the reply of `transform`
//!   boink to plugin  {"op":"update","plugin":"routes","paths":["Post.md"]}
//!   plugin to boink  {"ok":true,"modules":["Routes"]}
//!   boink to plugin  {"op":"finish"}

const std = @import("std");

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
    /// What the plugin's code is, for the transform cache (design 6): the runner key of a
    /// Roc plugin, the `sha256` and the options of an Exe plugin.
    ident: []const u8 = "",
};

/// The extensions boink owns itself: no plugin claims them.
const own = [_][]const u8{ ".boink", ".roc", ".map" };

/// The plugins of an app, in the order of its list.
pub const Table = struct {
    entries: std.ArrayList(Entry) = .empty,

    /// Add a plugin; a message when it cannot be added (the run fails with it): a second
    /// plugin of the same name, an extension that is not `.name`, one that boink owns, or one
    /// that an earlier plugin claims (version 1: one plugin per extension).
    pub fn add(t: *Table, a: std.mem.Allocator, e: Entry) !?[]const u8 {
        for (t.entries.items) |o| if (std.mem.eql(u8, o.name, e.name))
            return try std.fmt.allocPrint(a, "Two plugins are named `{s}`. Give each plugin of the list its own name.", .{e.name});
        for (e.claims, 0..) |x, k| {
            if (x.len < 2 or x[0] != '.' or std.mem.indexOfAny(u8, x[1..], "./\\ ") != null)
                return try std.fmt.allocPrint(a, "The plugin `{s}` claims `{s}`. A claim is an extension: a dot and a name, as `.md`.", .{ e.name, x });
            for (own) |b| if (std.mem.eql(u8, x, b))
                return try std.fmt.allocPrint(a, "The plugin `{s}` claims `{s}`. boink reads `{s}` files itself; a plugin cannot claim them.", .{ e.name, x, x });
            for (e.claims[0..k]) |y| if (std.mem.eql(u8, x, y))
                return try std.fmt.allocPrint(a, "The plugin `{s}` claims `{s}` two times.", .{ e.name, x });
            for (t.entries.items) |o| for (o.claims) |y| if (std.mem.eql(u8, x, y))
                return try std.fmt.allocPrint(a, "The plugins `{s}` and `{s}` both claim `{s}`. One plugin owns an extension: remove the claim from one of them.", .{ o.name, e.name, x });
        }
        try t.entries.append(a, e);
        return null;
    }

    /// The plugin that claims `file` by its extension.
    pub fn claimant(t: *const Table, file: []const u8) ?*const Entry {
        const ext = std.fs.path.extension(file);
        if (ext.len < 2) return null;
        for (t.entries.items) |*e| for (e.claims) |x| if (std.mem.eql(u8, x, ext)) return e;
        return null;
    }
};

// ---- protocol messages ----

pub const Dep = struct { path: []const u8, text: []const u8 };

/// A file as boink gives it to `transform`: its name, its bytes, and the bytes of the
/// files the last run of the plugin named as its dependencies.
pub const Input = struct { file: []const u8, text: []const u8, deps: []const Dep = &.{} };

pub const Diag = struct { line: u32 = 1, col: u32 = 1, title: []const u8 = "", text: []const u8 = "" };

pub const Info = struct {
    name: []const u8,
    version: []const u8 = "",
    /// `roc`, `builtin` or `exe` (the kind of `Build.roc`'s entry).
    kind: []const u8 = "roc",
    claims: []const []const u8 = &.{},
    virtual: []const []const u8 = &.{},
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
    plugin: ?[]const u8 = null,
    @"error": ?[]const u8 = null,
};

/// The reply to `transform` (and `load`). `runs` is the map as text (srcmap.zig).
pub const Transformed = struct {
    ok: bool,
    kind: []const u8 = "boink",
    text: []const u8 = "",
    runs: []const u8 = "",
    deps: []const []const u8 = &.{},
    diags: []const Diag = &.{},
};

pub const ConfigureRequest = struct {
    op: []const u8 = "configure",
    boink: []const u8,
    schema: []const u8,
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
    try std.testing.expect(t.claimant("Post.md.bak") == null);
    const second = (try t.add(a, .{ .name = "md2", .claims = &.{".md"} })).?;
    try std.testing.expect(std.mem.indexOf(u8, second, "`md` and `md2` both claim `.md`") != null);
    try std.testing.expect(std.mem.indexOf(u8, (try t.add(a, .{ .name = "md" })).?, "Two plugins are named `md`") != null);
    try std.testing.expect(std.mem.indexOf(u8, (try t.add(a, .{ .name = "b", .claims = &.{".boink"} })).?, "boink reads `.boink` files itself") != null);
    try std.testing.expect(std.mem.indexOf(u8, (try t.add(a, .{ .name = "c", .claims = &.{"md"} })).?, "A claim is an extension") != null);
    try std.testing.expect(std.mem.indexOf(u8, (try t.add(a, .{ .name = "d", .claims = &.{".a.b"} })).?, "A claim is an extension") != null);
    try std.testing.expect(std.mem.indexOf(u8, (try t.add(a, .{ .name = "e", .claims = &.{ ".x", ".x" } })).?, "two times") != null);
    // A refused plugin is not in the table.
    try std.testing.expectEqual(@as(usize, 2), t.entries.items.len);
}

test "protocol: requests as lines, replies from lines" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings(
        "{\"op\":\"configure\",\"boink\":\"0.20.0\",\"schema\":\"html\",\"options\":\"\"}\n",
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
    try std.testing.expectError(error.BadReply, decode(Transformed, a, "{\"text\":1}"));
    try std.testing.expectError(error.BadReply, decode(Transformed, a, "not json"));
}
