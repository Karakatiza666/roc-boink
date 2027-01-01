//! The plugin runner (PL1 P8, P9): an app's `Build.roc` is a Roc app on the boink plugin
//! platform (platforms/plugin) whose one export is `build : Build` (`plugins` and `web`). boink builds it
//! with roc into the runner, starts the runner once per run, and speaks the protocol of
//! plugin.zig with it: `configure` once, `web`, `npm`, `server`, `apps` and `macos` once, then
//! `transform` per claimed file, then `finish`.
//!
//! The runner is cached by a key (`key`): the bytes of `Build.roc`, the roc version, the
//! boink version and the hash of the boink executable (`buildId`), the target, the files of
//! `sources` (each path package that the build imports, directly or not, the platform host,
//! `import "file"` files and the app's own modules), and the location of each URL package
//! (roc checks its hash).
//!
//! A package of the runner imports files of its own directory only, as `roc bundle` requires
//! (docs/design/plugin-imports-design.md, plugin_path.zig `moduleImport`). `sources` checks each
//! file of each path package before boink reads it, and a refusal stops the build before the key.
//! roc takes a URL package from its cache with no such limit, so before a runner is built boink
//! walks them there too (`urlRefusal`): their imports, and the packages that they name, which are
//! URLs or paths inside the package. `Build.roc` and the app's modules have no limit. Store: `<app dir>/.boink/<app>/runner/<key>/runner` (`runner.exe` on
//! Windows, roc_target.zig `runnerName`). The key names
//! the plugin's code in the transform cache (main.zig), so a new key drops its stored outputs.
//!
//! Errors (design 3.7), each in the form of diag.zig:
//!
//! | Error                                      | Where it is told                               |
//! |--------------------------------------------|------------------------------------------------|
//! | roc cannot build `Build.roc` or a plugin   | roc's report as it is, then one boink line     |
//! | `Err(text)` from `configure`               | `PLUGIN CONFIG` at the plugin's line of Build.roc |
//! | `Err(diags)` from `transform`              | each diag at the input file (main.zig)          |
//! | a crash in a hook (`crash`, an overflow)   | `PLUGIN CRASH` at the input file                |
//! | the time, output or memory limit           | `PLUGIN LIMIT` at the input file; boink stops the runner by its PID |
//! | a reply that is not a reply                | `PLUGIN RUNNER` at the input file               |
//! | a `Web` with an unusable path or base      | `WEB PATH`, `WEB BASE` at the `web` of Build.roc |
//! | an unusable `server` or `apps` (project.zig) | `SERVER FILE`, `SERVER PATH`, `PROJECT APP` at that field |
//! | an unusable `macos` (macapp.zig)           | `MACOS BUNDLE` at its builder call             |
//! | `.export` with `Web.single` or `urls(Hash)` | `EXPORT SITE` there                           |
//! | an `origin` of `.export` that is not one    | `WEB ORIGIN` there                              |

const std = @import("std");
const sortm = @import("sort.zig");
const builtin = @import("builtin");
const Io = std.Io;
const FileHash = @import("file_hash.zig").FileHash;
const pluginm = @import("plugin.zig");
const diagm = @import("diag.zig");
const gen = @import("gen.zig");
const devm = @import("dev.zig");
const roc_targetm = @import("roc_target.zig");
const plugin_pathm = @import("plugin_path.zig");
const stagem = @import("stage.zig");
const npmm = @import("npm.zig");
const crashm = @import("crash.zig");
const limitm = @import("limit.zig");
const projectm = @import("project.zig");
const macappm = @import("macapp.zig");

/// The limits of one request (design 3.6): the time until the reply line, and its size.
/// `BOINK_PLUGIN_TIMEOUT_MS` sets the time (the tests use a short one).
pub const Limits = struct {
    time_ms: i64 = 10_000,
    out_max: usize = 64 << 20,
    /// Those of a hook for a batch of files (`needs`, `emit`, `join`), and the time of one run of a tool.
    batch_time_ms: i64 = 120_000,
    batch_out_max: usize = 512 << 20,
};

/// The file of an app that declares its plugins.
pub const build_file = "Build.roc";

/// What to look at when the build of the runner reaches a limit: the plugins of `Build.roc`.
fn loopHint(a: std.mem.Allocator, build_src: []const u8) ![]const u8 {
    var plugins: std.ArrayList(u8) = .empty;
    for (try headerLocations(a, build_src)) |loc| {
        for ([_][]const u8{ "platforms/plugin/main.roc", "packages/plugin/main.roc", "/roc-boink-plugin" }) |own| {
            if (std.mem.indexOf(u8, loc, own) != null) break;
        } else try plugins.print(a, "{s}`{s}`", .{ if (plugins.items.len > 0) ", " else "", loc });
    }
    const of_plugin = if (plugins.items.len > 0) try std.mem.concat(a, u8, &.{ " or of a plugin (", plugins.items, ")" }) else "";
    return std.fmt.allocPrint(a, "A constant of `Build.roc`{s} can have a loop with no end.", .{of_plugin});
}

test "loopHint: the plugins, without the platform and the package of boink" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "app [build] {\n\tpf: platform \"../platforms/plugin/main.roc\",\n\tplugin: \"../packages/plugin/main.roc\",\n\tupper: \"plugins/upper/main.roc\",\n}\n";
    try std.testing.expectEqualStrings("A constant of `Build.roc` or of a plugin (`plugins/upper/main.roc`) can have a loop with no end.", try loopHint(arena.allocator(), src));
}

/// The quoted locations of an app, package or platform header: the platform and every
/// package, in order. Empty when `src` has no such header.
pub fn headerLocations(a: std.mem.Allocator, src: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var p: usize = 0;
    while (p < src.len) : (p += 1) {
        if (src[p] == '#') {
            p = std.mem.indexOfScalarPos(u8, src, p, '\n') orelse return out.items;
        } else if (!std.ascii.isWhitespace(src[p])) break;
    }
    const rest = src[p..];
    const platform = std.mem.startsWith(u8, rest, "platform");
    if (!platform and !std.mem.startsWith(u8, rest, "app") and !std.mem.startsWith(u8, rest, "package")) return out.items;
    // A platform's packages are the block after the word `packages`.
    var word = !platform;
    var open: usize = p;
    while (open < src.len) : (open += 1) switch (src[open]) {
        '#' => open = std.mem.indexOfScalarPos(u8, src, open, '\n') orelse return out.items,
        '"' => open = std.mem.indexOfScalarPos(u8, src, open + 1, '"') orelse return out.items,
        '{' => if (word) break,
        else => if (!word and std.mem.startsWith(u8, src[open..], "packages")) {
            word = true;
        },
    };
    p = open + 1;
    while (p < src.len and src[p] != '}') : (p += 1) {
        if (src[p] == '#') {
            p = std.mem.indexOfScalarPos(u8, src, p, '\n') orelse return out.items;
            continue;
        }
        if (src[p] != '"') continue;
        const end = std.mem.indexOfScalarPos(u8, src, p + 1, '"') orelse return out.items;
        const before = std.mem.trimEnd(u8, src[open + 1 .. p], " \t\r\n");
        const is_pin = std.mem.endsWith(u8, before, "roc:") and (before.len == 4 or !(std.ascii.isAlphanumeric(before[before.len - 5]) or before[before.len - 5] == '_'));
        if (!is_pin) try out.append(a, src[p + 1 .. end]);
        p = end;
    }
    return out.items;
}

pub fn isUrl(loc: []const u8) bool {
    return std.mem.indexOf(u8, loc, "://") != null;
}

/// The runner's cache key (module doc). `roc_version` is roc's `version` line; `got` is
/// `sources` of `build_src`; `boink` is `buildId`.
pub fn key(a: std.mem.Allocator, io: Io, build_src: []const u8, got: Sources, roc_version: []const u8, boink: u64) !u64 {
    var h = FileHash.init(0x504c31);
    const part = struct {
        fn f(hh: *FileHash, bytes: []const u8) void {
            var n: [8]u8 = undefined;
            std.mem.writeInt(u64, &n, bytes.len, .little);
            hh.update(&n);
            hh.update(bytes);
        }
    }.f;
    part(&h, build_src);
    // Only a runner that is not built with speed has another key, so no other runner changes.
    const opt = runnerOpt(got.urls);
    if (!std.mem.eql(u8, opt, "--opt=speed")) part(&h, opt);
    part(&h, roc_version);
    part(&h, gen.version);
    part(&h, std.mem.asBytes(&boink));
    part(&h, @tagName(builtin.cpu.arch));
    part(&h, @tagName(builtin.os.tag));
    if (roc_targetm.host()) |t| part(&h, t.name);
    for (try headerLocations(a, build_src)) |loc| part(&h, loc);
    for (got.files) |f| {
        part(&h, f.name);
        part(&h, Io.Dir.cwd().readFileAlloc(io, f.path, a, .limited(256 << 20)) catch "");
    }
    return h.final();
}

/// A file that the build of `Build.roc` reads: its name in its package, and its path.
pub const Source = struct { name: []const u8, path: []const u8 };

/// A path of a package that boink does not read, or a package that it does not build with:
/// the message PLUGIN PATH at the place `at` of the file `file`.
pub const Refusal = struct {
    file: []const u8,
    src: []const u8 = "",
    at: usize = 0,
    text: []const u8,

    pub fn write(r: Refusal, a: std.mem.Allocator, err: *std.ArrayList(u8)) !void {
        var d: diagm.Diag = .{ .gpa = a, .file = r.file, .src = r.src };
        if (d.report(r.at, "PLUGIN PATH", "{s}", .{r.text}) == error.OutOfMemory) return error.OutOfMemory;
        try err.appendSlice(a, d.out.items);
    }
};

pub const Sources = struct {
    /// The files that boink may read, in a fixed order.
    files: []const Source,
    /// The URL packages that `Build.roc` and the path packages name, for `urlRefusal`.
    urls: []const []const u8 = &.{},
    /// The first path that is refused; its file is not in `files`.
    refusal: ?Refusal = null,
};

/// The files of the build of `build_src`, `Build.roc` aside, in a fixed order: the files of
/// each path package that a header names, followed from package to package (`rocFiles`),
/// each `import "file"` of those, and the modules that `Build.roc` imports from the app.
/// Each file of a package passes the rule of its package (`packageFiles`).
pub fn sources(a: std.mem.Allocator, io: Io, app_dir: []const u8, build_src: []const u8) !Sources {
    return walk(a, io, app_dir, build_src, true);
}

/// `sources` with no rule, for a header that is the app's own (rebuild.zig): the app's
/// packages may import any file.
pub fn allSources(a: std.mem.Allocator, io: Io, app_dir: []const u8, build_src: []const u8) ![]const Source {
    return (try walk(a, io, app_dir, build_src, false)).files;
}

fn walk(a: std.mem.Allocator, io: Io, app_dir: []const u8, build_src: []const u8, checked: bool) !Sources {
    var out: std.ArrayList(Source) = .empty;
    var urls: std.ArrayList([]const u8) = .empty;
    var refusal: ?Refusal = null;
    // Directory and location of each package still to read.
    var todo: std.ArrayList([2][]const u8) = .empty;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    for (try headerLocations(a, build_src)) |loc| try todo.append(a, .{ app_dir, loc });
    var next: usize = 0;
    while (next < todo.items.len) : (next += 1) {
        const from, const loc = todo.items[next];
        if (isUrl(loc)) {
            try urls.append(a, loc);
            continue;
        }
        const main = try std.fs.path.resolve(a, &.{ from, loc });
        if ((try seen.getOrPut(a, main)).found_existing) continue;
        const dir = std.fs.path.dirname(main) orelse ".";
        if (checked) {
            try packageFiles(a, io, dir, loc, &out, &refusal);
            // main.roc passed the rule if it is in `out`.
            const listed = for (out.items) |f| {
                if (std.mem.eql(u8, f.path, try std.fs.path.join(a, &.{ dir, std.fs.path.basename(main) }))) break true;
            } else false;
            if (!listed) continue;
        } else {
            for (try packageList(a, io, dir, null)) |f| {
                const path = try std.fs.path.join(a, &.{ dir, f });
                try out.append(a, .{ .name = f, .path = path });
                if (std.mem.endsWith(u8, f, ".roc")) try imports(a, io, path, Io.Dir.cwd().readFileAlloc(io, path, a, .limited(256 << 20)) catch "", &out, null);
            }
        }
        const src = Io.Dir.cwd().readFileAlloc(io, main, a, .limited(16 << 20)) catch continue;
        for (try headerLocations(a, src)) |l| try todo.append(a, .{ dir, l });
    }
    var own: std.ArrayList([]const u8) = .empty;
    try imports(a, io, try std.fs.path.join(a, &.{ app_dir, build_file }), build_src, &out, &own);
    var k: usize = 0;
    while (k < own.items.len) : (k += 1) {
        const path = own.items[k];
        try imports(a, io, path, Io.Dir.cwd().readFileAlloc(io, path, a, .limited(16 << 20)) catch "", &out, &own);
    }
    return .{ .files = out.items, .urls = urls.items, .refusal = refusal };
}

/// The files of the package in `dir` (`rocFiles`), sorted. With `links`: the links to a
/// directory that a module name can go through (it starts with a capital letter).
fn packageList(a: std.mem.Allocator, io: Io, dir: []const u8, links: ?*std.ArrayList([]const u8)) ![]const []const u8 {
    var files: std.ArrayList([]const u8) = .empty;
    try listFiles(a, io, dir, "", &files, links);
    sortm.texts(files.items);
    return files.items;
}

/// The files of the package in `dir`, and each `import "file"` of its modules, into `out`.
/// Each path passes plugin_path.zig with the package directory as the root; the first that
/// does not goes to `refusal`, and boink reads nothing through it. `package` is the name of
/// the package as its parent gives it.
fn packageFiles(a: std.mem.Allocator, io: Io, dir: []const u8, package: []const u8, out: *std.ArrayList(Source), refusal: *?Refusal) !void {
    const root: plugin_pathm.Root = .{ .dir = dir, .kind = .package };
    const rule = "so boink does not build the plugin runner. A package imports files of its own directory only, as `roc bundle` requires.";
    var links: std.ArrayList([]const u8) = .empty;
    const files = try packageList(a, io, dir, &links);
    // roc can read a module through such a link, and boink does not walk it.
    if (links.items.len > 0 and refusal.* == null) refusal.* = .{
        .file = try std.fs.path.join(a, &.{ dir, links.items[0] }),
        .text = try std.fmt.allocPrint(a, "The package `{s}` has the link `{s}` to a directory. boink does not follow it, so boink does not build the plugin runner. Move the directory to that place.", .{ package, links.items[0] }),
    };
    for (files) |f| {
        const name = try a.dupe(u8, f);
        if (std.fs.path.sep != '/') std.mem.replaceScalar(u8, name, std.fs.path.sep, '/');
        const path = try std.fs.path.join(a, &.{ dir, f });
        switch (try plugin_pathm.resolveIn(a, io, root, name)) {
            .ok => {},
            .refused => |why| {
                if (refusal.* == null) refusal.* = .{ .file = path, .text = try std.fmt.allocPrint(a, "The package `{s}` has the file `{s}`. That path {s}, so boink does not build the plugin runner. The files of a package are in its own directory.", .{ package, name, why }) };
                continue;
            },
        }
        try out.append(a, .{ .name = f, .path = path });
        if (!std.mem.endsWith(u8, f, ".roc")) continue;
        const src = Io.Dir.cwd().readFileAlloc(io, path, a, .limited(256 << 20)) catch continue;
        var found: std.ArrayList(plugin_pathm.FileImport) = .empty;
        try plugin_pathm.fileImports(a, src, &found);
        for (found.items) |i| switch (try plugin_pathm.moduleImport(a, io, root, name, i.path)) {
            .ok => |real| try out.append(a, .{ .name = i.path, .path = real }),
            .refused => |why| if (refusal.* == null) {
                refusal.* = .{ .file = path, .src = src, .at = i.at, .text = try std.fmt.allocPrint(a, "The package `{s}` imports the file `{s}` in {s}. That path {s}, {s}", .{ package, i.path, name, why, rule }) };
            },
        };
    }
}

/// The URL packages `urls` (and theirs) in roc's cache, checked before roc builds with them:
/// each file import stays in its package (`packageFiles`), and a path package that one names
/// is inside it. When one is not in the cache yet, `roc deps` of `Build.roc` downloads them.
/// Null when all pass; else true after a message.
fn urlRefusal(a: std.mem.Allocator, io: Io, err: *std.ArrayList(u8), o: Options, build_path: []const u8, urls: []const []const u8) !bool {
    var todo: std.ArrayList([]const u8) = .empty;
    try todo.appendSlice(a, urls);
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var downloaded = false;
    var next: usize = 0;
    while (next < todo.items.len) : (next += 1) {
        const url = todo.items[next];
        if ((try seen.getOrPut(a, url)).found_existing) continue;
        const hash = stagem.urlHash(url) orelse {
            try err.print(a, "boink: cannot check the package {s}: boink knows the URL of a `.tar.zst` bundle only\n", .{url});
            return true;
        };
        const dir = (if (o.env) |env| try stagem.cacheDir(a, env, hash) else null) orelse {
            try err.print(a, "boink: cannot check the package {s}: {s}\n", .{ url, stagem.no_cache_dir });
            return true;
        };
        const main = try std.fs.path.join(a, &.{ dir, "main.roc" });
        if (Io.Dir.cwd().access(io, main, .{})) |_| {} else |_| {
            var said: []const u8 = "";
            if (!downloaded) {
                downloaded = true;
                const res = limitm.run(a, io, .{ .name = "`roc deps`", .kind = .roc, .file = build_path }, .{ .argv = &.{ o.roc, "deps", try rocPath(a, build_path) } }) catch |e| {
                    try err.print(a, "boink: cannot run {s}: {s}\n", .{ o.roc, @errorName(e) });
                    return true;
                };
                said = try std.mem.concat(a, u8, &.{ res.stdout, res.stderr });
            }
            Io.Dir.cwd().access(io, main, .{}) catch {
                try err.print(a, "{s}boink: roc did not download {s}: {s} is missing\n", .{ said, url, main });
                return true;
            };
        }
        var files: std.ArrayList(Source) = .empty;
        var refusal: ?Refusal = null;
        try packageFiles(a, io, dir, url, &files, &refusal);
        // The headers: the package's own, then those of the path packages inside it. `rel`
        // is the place of a header from the package directory.
        var headers: std.ArrayList([]const u8) = .empty;
        try headers.append(a, "main.roc");
        var h: usize = 0;
        while (h < headers.items.len and refusal == null) : (h += 1) {
            const rel = headers.items[h];
            const path = try std.fs.path.join(a, &.{ dir, rel });
            // Passed already: `main.roc` by `packageFiles`, the others below.
            const src = Io.Dir.cwd().readFileAlloc(io, path, a, .limited(16 << 20)) catch continue;
            for (try headerLocations(a, src)) |loc| {
                if (isUrl(loc)) {
                    try todo.append(a, loc);
                    continue;
                }
                const at = if (std.mem.lastIndexOfScalar(u8, rel, '/')) |n| try std.mem.concat(a, u8, &.{ rel[0 .. n + 1], loc }) else loc;
                switch (try plugin_pathm.resolveAs(a, io, .{ .dir = dir, .kind = .package }, at, loc)) {
                    .refused => |why| {
                        refusal = .{ .file = path, .src = src, .at = std.mem.indexOf(u8, src, loc) orelse 0, .text = try std.fmt.allocPrint(a, "The package `{s}` names the package `{s}`. That path {s}, so boink does not build the plugin runner. A package from a URL names URL packages, or packages inside its own directory.", .{ url, loc, why }) };
                        break;
                    },
                    .ok => |real| {
                        const known = for (headers.items) |had| {
                            if (std.mem.eql(u8, had, at)) break true;
                        } else false;
                        // More than 100 headers is a cycle of paths (`a/../a/..`).
                        if (known or headers.items.len > 100) continue;
                        try headers.append(a, at);
                        // The nested package has its own directory as its root.
                        try packageFiles(a, io, std.fs.path.dirname(real) orelse ".", loc, &files, &refusal);
                    },
                }
            }
        }
        if (refusal) |r| {
            try r.write(a, err);
            return true;
        }
    }
    return false;
}

/// The imports of the file `path`: each `import "file"` into `out`; with `own` (the app's
/// modules), each module that is a file beside it into `own` and `out`, once.
pub fn imports(a: std.mem.Allocator, io: Io, path: []const u8, src: []const u8, out: *std.ArrayList(Source), own: ?*std.ArrayList([]const u8)) !void {
    const dir = std.fs.path.dirname(path) orelse ".";
    var found: std.ArrayList(plugin_pathm.FileImport) = .empty;
    try plugin_pathm.fileImports(a, src, &found);
    for (found.items) |i| try out.append(a, .{ .name = i.path, .path = try std.fs.path.join(a, &.{ dir, i.path }) });
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |line| {
        const l = std.mem.trimStart(u8, line, " \t");
        if (!std.mem.startsWith(u8, l, "import ")) continue;
        const what = std.mem.trimStart(u8, l["import ".len..], " \t");
        if (std.mem.startsWith(u8, what, "\"")) continue;
        const list = own orelse continue;
        var end: usize = 0;
        while (end < what.len and (std.ascii.isAlphanumeric(what[end]) or what[end] == '_' or what[end] == '.')) end += 1;
        // `A.B` may be `A/B.roc`, or a type `B` of `A.roc`.
        var parts = std.mem.splitScalar(u8, what[0..end], '.');
        var rel: []const u8 = "";
        while (parts.next()) |part| {
            rel = if (rel.len == 0) part else try std.fs.path.join(a, &.{ rel, part });
            const name = try std.mem.concat(a, u8, &.{ rel, ".roc" });
            const file = try std.fs.path.join(a, &.{ dir, name });
            Io.Dir.cwd().access(io, file, .{}) catch continue;
            for (list.items) |f| {
                if (std.mem.eql(u8, f, file)) break;
            } else {
                try list.append(a, file);
                try out.append(a, .{ .name = name, .path = file });
            }
        }
    }
}

/// The hash of the boink that runs (its executable), so that no boink reuses the output of
/// another build. `store` keeps it with the size, times and inode of the executable, and
/// the executable is read again only when one of them changes.
pub fn buildId(a: std.mem.Allocator, io: Io, store: []const u8) !u64 {
    return fileId(a, io, try std.process.executablePathAlloc(io, a), store);
}

fn fileId(a: std.mem.Allocator, io: Io, path: []const u8, store: []const u8) !u64 {
    const st = try Io.Dir.cwd().statFile(io, path, .{});
    const stamp = try std.fmt.allocPrint(a, "{s} {d} {d} {d} {d}\n", .{ path, st.size, st.mtime.nanoseconds, st.ctime.nanoseconds, st.inode });
    const had = Io.Dir.cwd().readFileAlloc(io, store, a, .limited(1 << 16)) catch "";
    if (had.len == stamp.len + 16 and std.mem.startsWith(u8, had, stamp))
        if (std.fmt.parseInt(u64, had[stamp.len..], 16)) |id| return id else |_| {};
    const id = FileHash.hash(0, try Io.Dir.cwd().readFileAlloc(io, path, a, .limited(1 << 30)));
    // A store that cannot be written costs a hash in each run, no more.
    if (std.fs.path.dirname(store)) |d| Io.Dir.cwd().createDirPath(io, d) catch {};
    Io.Dir.cwd().writeFile(io, .{ .sub_path = store, .data = try std.fmt.allocPrint(a, "{s}{x:0>16}", .{ stamp, id }) }) catch {};
    return id;
}

/// The `.roc` files under `dir` (relative names), and a platform host
/// (`targets/<target>/libhost.a`), but not the runner's host of another target (roc_target.zig
/// `foreignHost`). Hidden directories (`.boink`, `.git`) are skipped.
pub fn rocFiles(a: std.mem.Allocator, io: Io, root: []const u8, rel: []const u8, out: *std.ArrayList([]const u8)) !void {
    return listFiles(a, io, root, rel, out, null);
}

/// `rocFiles`; with `links`, the links to a directory with a capital letter first.
fn listFiles(a: std.mem.Allocator, io: Io, root: []const u8, rel: []const u8, out: *std.ArrayList([]const u8), links: ?*std.ArrayList([]const u8)) !void {
    var d = Io.Dir.cwd().openDir(io, try std.fs.path.join(a, &.{ root, rel }), .{ .iterate = true }) catch return;
    defer d.close(io);
    var it = d.iterate();
    while (try it.next(io)) |e| {
        if (e.name.len == 0 or e.name[0] == '.') continue;
        const name = if (rel.len == 0) try a.dupe(u8, e.name) else try std.fs.path.join(a, &.{ rel, e.name });
        switch (e.kind) {
            .directory => try listFiles(a, io, root, name, out, links),
            .file, .sym_link => if (std.mem.endsWith(u8, e.name, ".roc") or
                (std.mem.eql(u8, e.name, "libhost.a") and !roc_targetm.foreignHost(name, roc_targetm.host()))) try out.append(a, name),
            else => {},
        }
        if (e.kind == .sym_link and std.ascii.isUpper(e.name[0])) if (links) |l| {
            if (d.openDir(io, e.name, .{})) |sub| {
                sub.close(io);
                try l.append(a, name);
            } else |_| {}
        };
    }
}

/// What the request was, for the messages.
pub const What = struct { hook: []const u8, file: []const u8 = "", src: []const u8 = "" };

pub const Runner = struct {
    a: std.mem.Allocator,
    io: Io,
    err: *std.ArrayList(u8),
    child: std.process.Child,
    mr_buf: Io.File.MultiReader.Buffer(2) = undefined,
    mr: Io.File.MultiReader = undefined,
    limits: Limits,
    app_dir: []const u8,
    /// The runner ended or was stopped: no more requests.
    dead: bool = false,
    /// The process in the messages: the plugin runner, or an Exe plugin's program.
    who: []const u8 = "plugin runner",

    /// How an Exe plugin starts (design 7): its working directory is the staged directory,
    /// and its environment is empty except `PATH` and `BOINK_*`.
    pub const Spawn = struct { cwd: ?[]const u8 = null, env: ?*const std.process.Environ.Map = null };

    /// Start the runner (`argv`). The Runner must not move after this (the reader points
    /// into it).
    pub fn start(r: *Runner, argv: []const []const u8) !void {
        return r.startWith(argv, .{});
    }

    pub fn startWith(r: *Runner, argv: []const []const u8, sp: Spawn) !void {
        var args = argv;
        if (builtin.os.tag == .windows) {
            const copy = try r.a.dupe([]const u8, argv);
            copy[0] = try spawnPath(r.a, copy[0]);
            args = copy;
        }
        r.child = try limitm.spawn(r.io, .{ .name = try std.fmt.allocPrint(r.a, "the {s}", .{r.who}), .file = build_file }, .{
            .argv = args,
            .stdin = .pipe,
            .stdout = .pipe,
            .stderr = .pipe,
            .cwd = if (sp.cwd) |c| .{ .path = c } else .inherit,
            .environ_map = sp.env,
        });
        r.mr.init(r.a, r.io, r.mr_buf.toStreams(), &.{ r.child.stdout.?, r.child.stderr.? });
    }

    /// One message in the form of diag.zig, at the start of `what.file` (or `Build.roc`).
    fn tell(r: *Runner, what: What, title: []const u8, comptime fmt: []const u8, args: anytype) !void {
        var d: diagm.Diag = .{ .gpa = r.a, .file = if (what.file.len > 0) what.file else build_file, .src = what.src };
        if (d.report(0, title, fmt, args) == error.OutOfMemory) return error.OutOfMemory;
        try r.err.appendSlice(r.a, d.out.items);
    }

    /// Stop the runner by its PID, with its children, and wait for it.
    fn stop(r: *Runner) void {
        if (r.dead) return;
        r.dead = true;
        limitm.kill(r.io, &r.child);
    }

    /// The subject of a message: the plugin `plugin`, or the runner itself when `plugin` is
    /// empty (`configure` of a Build.roc runner is asked before any plugin is known).
    fn subject(r: *Runner, plugin: []const u8) ![]const u8 {
        if (plugin.len == 0) return std.fmt.allocPrint(r.a, "The {s}", .{r.who});
        return std.fmt.allocPrint(r.a, "The plugin `{s}`", .{plugin});
    }

    /// Send one request line; the reply line, or null after a message (the runner is then
    /// stopped). `plugin` names the plugin in the messages.
    pub fn request(r: *Runner, line: []const u8, plugin: []const u8, what: What) !?[]const u8 {
        const reply = try r.exchange(r.a, line, &.{}, .{ .time_ms = r.limits.time_ms, .out_max = r.limits.out_max }, plugin, what) orelse return null;
        return reply.line;
    }

    const Reply = struct { line: []const u8, blobs: []const []const u8 };

    /// `request` with raw bytes after the line, in both directions. The reply is in `a`.
    fn exchange(r: *Runner, a: std.mem.Allocator, line: []const u8, blobs: []const []const u8, limits: struct { time_ms: i64, out_max: usize }, plugin: []const u8, what: What) !?Reply {
        if (r.dead) return null;
        r.child.stdin.?.writeStreamingAll(r.io, line) catch {};
        for (blobs) |b| r.child.stdin.?.writeStreamingAll(r.io, b) catch {};
        const deadline: Io.Timeout = (Io.Timeout{ .duration = .{ .raw = .fromMilliseconds(limits.time_ms), .clock = .awake } }).toDeadline(r.io);
        const out = r.mr.reader(0);
        var scanned: usize = 0;
        // Of the line, its newline and the blobs. Null until the line is there.
        var total: ?usize = null;
        var line_len: usize = 0;
        var lengths: []const usize = &.{};
        while (true) {
            const have = out.buffered();
            if (total == null) if (std.mem.indexOfScalarPos(u8, have, scanned, '\n')) |nl| {
                line_len = nl;
                // A line that is no reply has no blobs: the caller tells it.
                lengths = if (pluginm.decode(pluginm.Blobs, a, have[0..nl])) |b| b.blobs else |_| &.{};
                var sum = nl + 1;
                for (lengths) |n| sum +|= n;
                total = sum;
            };
            scanned = have.len;
            if (total) |n| if (have.len >= n) {
                const reply_blobs = try a.alloc([]const u8, lengths.len);
                var at = line_len + 1;
                for (lengths, reply_blobs) |len, *b| {
                    b.* = try a.dupe(u8, have[at..][0..len]);
                    at += len;
                }
                const reply: Reply = .{ .line = try a.dupe(u8, have[0..line_len]), .blobs = reply_blobs };
                out.toss(n);
                return reply;
            };
            if (@max(have.len, total orelse 0) > limits.out_max) {
                r.stop();
                try r.tell(what, "PLUGIN LIMIT", "{s} gave more than {d} MiB for `{s}`, the output limit of one request. boink stopped the {s}.", .{ try r.subject(plugin), limits.out_max >> 20, what.hook, r.who });
                return null;
            }
            r.mr.fill(64 << 10, deadline) catch |e| switch (e) {
                error.Timeout => {
                    r.stop();
                    try r.tell(what, "PLUGIN LIMIT", "{s} did not answer `{s}` within {d} ms, the time limit of one request. boink stopped the {s}.", .{ try r.subject(plugin), what.hook, limits.time_ms, r.who });
                    return null;
                },
                error.EndOfStream => {
                    r.dead = true;
                    const term = limitm.wait(r.io, &r.child) catch null;
                    const how = if (term) |t| try std.fmt.allocPrint(r.a, "{f}", .{t}) else "it ended";
                    try r.tell(what, "PLUGIN CRASH", "The {s} ended in `{s}`{s} with no reply ({s}).{s}", .{ r.who, what.hook, if (plugin.len == 0) "" else try std.fmt.allocPrint(r.a, " of the plugin `{s}`", .{plugin}), how, try r.stderrNote() });
                    return null;
                },
                else => return e,
            };
        }
    }

    /// The runner's own output on stderr (`dbg`, a crash of the host), as a note.
    fn stderrNote(r: *Runner) ![]const u8 {
        const s = std.mem.trim(u8, r.mr.reader(1).buffered(), " \n");
        if (s.len == 0) return "";
        return std.fmt.allocPrint(r.a, " The {s} wrote:\n\n{s}", .{ r.who, s });
    }

    /// A failure reply of the runner (`crash`, `limit`, `error`): told, and true. False: the
    /// reply is not a failure of these kinds.
    pub fn failure(r: *Runner, reply: []const u8, plugin: []const u8, what: What) !bool {
        const F = struct { ok: bool = true, crash: ?[]const u8 = null, limit: ?[]const u8 = null, @"error": ?[]const u8 = null };
        const f = std.json.parseFromSliceLeaky(F, r.a, reply, .{ .ignore_unknown_fields = true, .allocate = .alloc_always }) catch {
            r.stop();
            try r.tell(what, "PLUGIN RUNNER", "The {s} gave a reply to `{s}` that is not a JSON object:\n\n    {s}", .{ r.who, what.hook, reply[0..@min(reply.len, 200)] });
            return true;
        };
        if (f.ok) return false;
        if (f.crash) |text| {
            r.dead = true;
            _ = limitm.wait(r.io, &r.child) catch {};
            try r.tell(what, "PLUGIN CRASH", "The plugin `{s}` crashed in `{s}`:\n\n    {s}", .{ plugin, what.hook, text });
            return true;
        }
        if (f.limit) |text| {
            r.dead = true;
            _ = limitm.wait(r.io, &r.child) catch {};
            try r.tell(what, "PLUGIN LIMIT", "{s} reached the {s} limit of the {s} in `{s}`.", .{ try r.subject(plugin), text, r.who, what.hook });
            return true;
        }
        if (f.@"error") |text| {
            try r.tell(what, "PLUGIN RUNNER", "{s}", .{text});
            return true;
        }
        return false;
    }

    /// `finish`, then the end of the runner: stopped by its PID when it does not end.
    pub fn finish(r: *Runner) void {
        if (r.dead) return;
        const line = pluginm.encode(r.a, .{ .op = "finish" }) catch return r.stop();
        if (r.request(line, "", .{ .hook = "finish" }) catch null) |_| {
            if (r.child.stdin) |s| s.close(r.io);
            r.child.stdin = null;
            r.dead = true;
            _ = limitm.wait(r.io, &r.child) catch {};
        } else r.stop();
        r.mr.deinit();
    }
};

/// The encoders of asset packs in a runner process of their own, so that several can run side by side.
pub const Packer = struct {
    r: Runner,
    err: std.ArrayList(u8) = .empty,

    /// `exe`: `pluginm.Entry.runner`.
    pub fn start(p: *Packer, a: std.mem.Allocator, io: Io, exe: []const u8) !void {
        p.* = .{ .r = .{ .a = a, .io = io, .err = undefined, .child = undefined, .limits = .{}, .app_dir = "" } };
        p.r.err = &p.err;
        try p.r.start(&.{exe});
    }

    /// The output of the encoder, in the memory of `start`. Null: `err` has the message.
    pub fn run(p: *Packer, args: []const []const u8, input: []const u8, time_ms: i64) !?[]const u8 {
        const what: What = .{ .hook = "pack" };
        const line = try pluginm.encode(p.r.a, pluginm.PackRequest{ .args = args, .blobs = .{input.len} });
        const reply = try p.r.exchange(p.r.a, line, &.{input}, .{ .time_ms = time_ms, .out_max = p.r.limits.batch_out_max }, "", what) orelse return null;
        if (try p.r.failure(reply.line, "", what)) return null;
        return if (reply.blobs.len == 1) reply.blobs[0] else null;
    }
};

/// One plugin of the runner: the `ctx` of its `pluginm.Transformer`.
const Bound = struct {
    runner: *Runner,
    name: []const u8,

    fn transform(p: *anyopaque, a: std.mem.Allocator, in: pluginm.Input) anyerror!pluginm.Transformed {
        const b: *Bound = @ptrCast(@alignCast(p));
        const r = b.runner;
        const what: What = .{ .hook = "transform", .file = try std.fs.path.join(a, &.{ r.app_dir, in.file }), .src = in.text };
        const line = try pluginm.encode(a, pluginm.TransformRequest{ .plugin = b.name, .file = in.file, .text = in.text, .deps = in.deps });
        const reply = try r.request(line, b.name, what) orelse return error.PluginReported;
        if (try r.failure(reply, b.name, what)) return error.PluginReported;
        return pluginm.decode(pluginm.Transformed, a, reply) catch {
            try r.tell(what, "PLUGIN RUNNER", "The {s} gave a reply to `transform` that is not a transform reply:\n\n    {s}", .{ r.who, reply[0..@min(reply.len, 200)] });
            return error.PluginReported;
        };
    }
};

fn boundLoad(p: *anyopaque, a: std.mem.Allocator, name: []const u8) anyerror!pluginm.Transformed {
    const b: *Bound = @ptrCast(@alignCast(p));
    const r = b.runner;
    const what: What = .{ .hook = "load", .file = name };
    const reply = try r.request(try pluginm.encode(a, pluginm.LoadRequest{ .plugin = b.name, .name = name }), b.name, what) orelse return error.PluginReported;
    if (try r.failure(reply, b.name, what)) return error.PluginReported;
    return pluginm.decode(pluginm.Transformed, a, reply) catch {
        try r.tell(what, "PLUGIN RUNNER", "The {s} gave a reply to `load` that is not a load reply:\n\n    {s}", .{ r.who, reply[0..@min(reply.len, 200)] });
        return error.PluginReported;
    };
}

fn boundUpdate(p: *anyopaque, a: std.mem.Allocator, paths: []const []const u8) anyerror![]const []const u8 {
    const b: *Bound = @ptrCast(@alignCast(p));
    const r = b.runner;
    const what: What = .{ .hook = "update" };
    const reply = try r.request(try pluginm.encode(a, pluginm.UpdateRequest{ .plugin = b.name, .paths = paths }), b.name, what) orelse return error.PluginReported;
    if (try r.failure(reply, b.name, what)) return error.PluginReported;
    const u = pluginm.decode(pluginm.Updated, a, reply) catch {
        try r.tell(what, "PLUGIN RUNNER", "The {s} gave a reply to `update` that is not an update reply:\n\n    {s}", .{ r.who, reply[0..@min(reply.len, 200)] });
        return error.PluginReported;
    };
    return u.modules;
}

/// One request about a batch: the reply of type `T` with its blobs, of which it has `count(reply)`.
fn boundBatch(comptime T: type, count: fn (T) usize, p: *anyopaque, a: std.mem.Allocator, hook: []const u8, line: []const u8, blobs: []const []const u8) anyerror!pluginm.WithBlobs(T) {
    const b: *Bound = @ptrCast(@alignCast(p));
    const r = b.runner;
    const what: What = .{ .hook = hook, .file = try std.fs.path.join(a, &.{ r.app_dir, build_file }) };
    const got = try r.exchange(a, line, blobs, .{ .time_ms = r.limits.batch_time_ms, .out_max = r.limits.batch_out_max }, b.name, what) orelse return error.PluginReported;
    if (try r.failure(got.line, b.name, what)) return error.PluginReported;
    if (pluginm.decode(T, a, got.line)) |reply| {
        if (count(reply) == got.blobs.len) return .{ .reply = reply, .blobs = got.blobs };
    } else |_| {}
    try r.tell(what, "PLUGIN RUNNER", "The {s} gave a reply to `{s}` that is not a reply to it:\n\n    {s}", .{ r.who, hook, got.line[0..@min(got.line.len, 200)] });
    return error.PluginReported;
}

fn opCount(n: pluginm.Needed) usize {
    return n.ops.len;
}

fn blobCount(e: pluginm.Emitted) usize {
    return e.files.len + e.values.len;
}

/// The line of `needs` or `emit`, and the blobs after it: the files, then `results`.
fn batchLine(p: *anyopaque, a: std.mem.Allocator, op: []const u8, batch: pluginm.Batch, results: []const []const u8) !struct { []const u8, []const []const u8 } {
    const b: *Bound = @ptrCast(@alignCast(p));
    const paths = try a.alloc([]const u8, batch.files.len);
    const blobs = try a.alloc([]const u8, batch.files.len + results.len);
    for (batch.files, paths, blobs[0..paths.len]) |f, *path, *blob| {
        path.* = f.path;
        blob.* = f.bytes;
    }
    @memcpy(blobs[paths.len..], results);
    const lengths = try a.alloc(usize, blobs.len);
    for (blobs, lengths) |blob, *n| n.* = blob.len;
    const line = try pluginm.encode(a, pluginm.BatchRequest{ .op = op, .plugin = b.name, .name = batch.name, .files = paths, .blobs = lengths });
    return .{ line, blobs };
}

fn boundNeeds(p: *anyopaque, a: std.mem.Allocator, batch: pluginm.Batch) anyerror!pluginm.WithBlobs(pluginm.Needed) {
    const line, const blobs = try batchLine(p, a, "needs", batch, &.{});
    return boundBatch(pluginm.Needed, opCount, p, a, "needs", line, blobs);
}

fn boundEmit(p: *anyopaque, a: std.mem.Allocator, batch: pluginm.Batch, results: []const []const u8) anyerror!pluginm.WithBlobs(pluginm.Emitted) {
    const line, const blobs = try batchLine(p, a, "emit", batch, results);
    return boundBatch(pluginm.Emitted, blobCount, p, a, "emit", line, blobs);
}

fn boundJoin(p: *anyopaque, a: std.mem.Allocator, facts: []const pluginm.Facts) anyerror!pluginm.WithBlobs(pluginm.Emitted) {
    const b: *Bound = @ptrCast(@alignCast(p));
    return boundBatch(pluginm.Emitted, blobCount, p, a, "join", try pluginm.encode(a, pluginm.JoinRequest{ .plugin = b.name, .facts = facts }), &.{});
}

/// The plugin `info` of `Build.roc` as boink calls it.
fn transformer(b: *Bound, entry: pluginm.Entry, hooks: pluginm.Hooks) pluginm.Transformer {
    return .{
        .entry = entry,
        .ctx = b,
        .transform = Bound.transform,
        .load = boundLoad,
        .update = boundUpdate,
        .needs = if (hooks.needs) boundNeeds else null,
        .emit = if (hooks.emit) boundEmit else null,
        .join = if (hooks.join) boundJoin else null,
    };
}

pub const Loaded = struct {
    /// Null: the app has no `Build.roc`.
    runner: ?*Runner,
    /// One process per Exe plugin, in the order of the list.
    exes: []const *Runner = &.{},
    plugins: []const pluginm.Transformer,
    /// What a web build writes (`Build.roc`'s `web`); the default when the app has no
    /// `Build.roc` or no `web` field.
    web: pluginm.Web = .{},
    /// The npm packages of the app (`Build.roc`'s `npm`).
    npm: ?npmm.Wanted = null,
    /// The server program (`Build.roc`'s `server`).
    server: ?projectm.Server = null,
    /// The app files of a project (`Build.roc`'s `apps`), from the app directory.
    apps: []const []const u8 = &.{},
    /// The `.app` data (`Build.roc`'s `macos`), for an app of the macOS platform only.
    macos: ?macappm.Bundle = null,

    /// `finish` to the runner and to each Exe plugin.
    pub fn finish(l: Loaded) void {
        if (l.runner) |r| r.finish();
        for (l.exes) |r| r.finish();
    }
};

pub const Options = struct {
    roc: []const u8,
    app_dir: []const u8,
    /// The app's name: the store is under `.boink/<name>/runner/`.
    name: []const u8,
    schema: []const u8,
    /// A build of `boink dev`.
    dev: bool = false,
    limits: Limits = .{},
    /// boink's environment: an Exe plugin gets its `PATH` and `BOINK_*` only.
    env: ?*const std.process.Environ.Map = null,
    /// False (`--no-build`, the language server): a runner that is not in the store is not
    /// built; `load` returns `error.RunnerNotBuilt` after one line.
    build: bool = true,
};

/// `Env.host` of a plugin.
fn hostName() []const u8 {
    return if (roc_targetm.host()) |row| row.name else "";
}

/// The `roc` that builds the runner, in place of the one of the app: for a plugin whose packages do
/// not compile with the Roc of the app. The runner is a program of its own, so the two can differ.
const roc_env = "BOINK_PLUGIN_ROC";

/// The plugins of the app in `o.app_dir`: none when it has no `Build.roc`; null after a
/// message (the runner did not build, `configure` failed, or an Exe plugin cannot start).
/// `error.RunnerNotBuilt`: `o.build` is false and the store has no runner for the key.
pub fn load(a: std.mem.Allocator, io: Io, err: *std.ArrayList(u8), given: Options) !?Loaded {
    var o = given;
    if (o.env) |env| if (env.get(roc_env)) |roc| {
        o.roc = roc;
    };
    const build_path = try std.fs.path.join(a, &.{ o.app_dir, build_file });
    const build_src = Io.Dir.cwd().readFileAlloc(io, build_path, a, .limited(16 << 20)) catch |e| switch (e) {
        error.FileNotFound => return .{ .runner = null, .plugins = &.{} },
        else => return e,
    };
    const boink = try buildId(a, io, try std.fs.path.join(a, &.{ o.app_dir, ".boink", "boink-id" }));
    const built = try buildRunner(a, io, err, o, build_path, build_src, boink) orelse return null;
    // Absolute, with one kind of separator: for the messages, and for `spawnPath`.
    const exe = try std.fs.path.resolveAlloc(a, &.{ try std.process.currentPathAlloc(io, a), built });
    const r = try a.create(Runner);
    r.* = .{ .a = a, .io = io, .err = err, .child = undefined, .limits = o.limits, .app_dir = o.app_dir };
    r.start(&.{exe}) catch |e| {
        try err.print(a, "boink: cannot start the plugin runner {s}: {s}\n", .{ exe, @errorName(e) });
        return null;
    };
    const what: What = .{ .hook = "configure", .file = build_path, .src = build_src };
    const line = try pluginm.encode(a, pluginm.ConfigureRequest{ .boink = gen.version, .schema = o.schema, .host = hostName(), .dev = o.dev });
    const reply = try r.request(line, "", what) orelse return null;
    const c = pluginm.decode(pluginm.Configured, a, reply) catch {
        _ = try r.failure(reply, "", what);
        r.finish();
        return null;
    };
    if (!c.ok) {
        if (c.plugin) |name| {
            try configError(a, err, build_path, build_src, name, c.@"error" orelse "");
        } else _ = try r.failure(reply, "", what);
        r.finish();
        return null;
    }
    const web = try loadWeb(a, err, r, build_path, build_src) orelse {
        r.finish();
        return null;
    };
    // A platform of an older release has no field `npm`, `server`, `apps` or `macos`, and
    // does not list the request.
    const npm = if (lists(c.ops, npmm.op)) try loadNpm(a, r, what) orelse {
        r.finish();
        return null;
    } else null;
    const server = if (lists(c.ops, pluginm.server_op)) try loadServer(a, io, r, o.app_dir, what, web) orelse {
        r.finish();
        return null;
    } else null;
    const apps: []const []const u8 = if (lists(c.ops, pluginm.apps_op)) try loadApps(a, io, r, o.app_dir, what) orelse {
        r.finish();
        return null;
    } else &.{};
    const macos = if (std.mem.eql(u8, o.schema, "macos") and lists(c.ops, pluginm.macos_op)) try loadMacos(a, r, what) orelse {
        r.finish();
        return null;
    } else null;
    var list: std.ArrayList(pluginm.Transformer) = .empty;
    var exes: std.ArrayList(*Runner) = .empty;
    var loaded: Loaded = .{ .runner = r, .plugins = &.{}, .web = web, .npm = npm, .server = server, .apps = apps, .macos = macos };
    for (c.plugins) |info| {
        if (std.mem.eql(u8, info.kind, "builtin")) {
            var d: diagm.Diag = .{ .gpa = a, .file = build_path, .src = build_src };
            if (d.report(useAt(build_src, info.name), "PLUGIN KIND", "The plugin `{s}` is a `Builtin` plugin. boink has no built-in plugins yet, so no `Builtin` entry can run. Use a Roc plugin (`BoinkPlugin.use`) or an `Exe` plugin.", .{info.name}) == error.OutOfMemory) return error.OutOfMemory;
            try err.appendSlice(a, d.out.items);
            loaded.exes = exes.items;
            loaded.finish();
            return null;
        }
        if (std.mem.eql(u8, info.kind, "exe")) {
            const x = try startExe(a, io, err, o, build_path, build_src, info, boink) orelse {
                loaded.exes = exes.items;
                loaded.finish();
                return null;
            };
            try exes.append(a, x.runner);
            try list.append(a, x.plugin);
            continue;
        }
        const b = try a.create(Bound);
        b.* = .{ .runner = r, .name = info.name };
        // The runner key (the store directory's name) covers Build.roc, its options and
        // every plugin's code.
        const ident = std.fs.path.basename(std.fs.path.dirname(exe) orelse "");
        try list.append(a, transformer(b, .{ .name = info.name, .version = info.version, .kind = .roc, .runner = exe, .claims = info.claims, .virtual = info.virtual, .folders = info.folders, .sources = info.sources, .tools = info.tools, .ident = ident }, info.hooks));
    }
    loaded.exes = exes.items;
    loaded.plugins = list.items;
    return loaded;
}

/// The `Web` of `Build.roc`: the reply of `web`, checked. Null after a message (`WEB PATH`,
/// `WEB BASE`, or a runner that did not answer). With `urls(Hash)` the base is not used
/// (the document's own path is the base): it is dropped with a warning (`WEB BASE HASH`)
/// and the base reads `/`.
fn loadWeb(a: std.mem.Allocator, err: *std.ArrayList(u8), r: *Runner, build_path: []const u8, build_src: []const u8) !?pluginm.Web {
    const what: What = .{ .hook = "web", .file = build_path, .src = build_src };
    const reply = try r.request(try pluginm.encode(a, pluginm.WebRequest{}), "", what) orelse return null;
    if (try r.failure(reply, "", what)) return null;
    const got = pluginm.decode(pluginm.WebReply, a, reply) catch null;
    var w = (if (got) |g| pluginm.webOf(g) else null) orelse {
        try r.tell(what, "PLUGIN RUNNER", "The {s} gave a reply to `web` that is not a web reply:\n\n    {s}", .{ r.who, reply[0..@min(reply.len, 200)] });
        return null;
    };
    var d: diagm.Diag = .{ .gpa = a, .file = build_path, .src = build_src };
    const at = webAt(build_src);
    if (try pluginm.webPathProblem(a, w.path)) |msg| {
        if (d.report(at, "WEB PATH", "{s}", .{msg}) == error.OutOfMemory) return error.OutOfMemory;
        try err.appendSlice(a, d.out.items);
        return null;
    }
    if (try pluginm.webBaseProblem(a, w.base)) |msg| {
        if (d.report(at, "WEB BASE", "{s}", .{msg}) == error.OutOfMemory) return error.OutOfMemory;
        try err.appendSlice(a, d.out.items);
        return null;
    }
    if (w.exports and (w.shape == .single or w.urls == .hash)) {
        if (d.report(at, "EXPORT SITE", "{s}", .{if (w.shape == .single)
            "`.export` writes one file for each page, and `Web.single` is one file. Use `Web.site(...)` with path URLs."
        else
            "A page with a hash URL has no file of its own. Use `Web.site(...)` with path URLs."}) == error.OutOfMemory) return error.OutOfMemory;
        try err.appendSlice(a, d.out.items);
        return null;
    }
    if (try pluginm.webOriginProblem(a, w.origin)) |msg| {
        if (d.report(at, "WEB ORIGIN", "{s}", .{msg}) == error.OutOfMemory) return error.OutOfMemory;
        try err.appendSlice(a, d.out.items);
        return null;
    }
    if (w.urls == .hash and !std.mem.eql(u8, w.base, "/")) {
        try d.warn(at, "WEB BASE HASH", "The base `{s}` of `Web` is ignored with `urls(Hash)`: hash URLs live in the document's own path, whatever it is. Remove `.base(...)`, or use `urls(Path)`.", .{w.base});
        try err.appendSlice(a, d.out.items);
        w.base = "/";
    }
    return w;
}

/// The `npm` of `Build.roc`. Null after a message.
fn loadNpm(a: std.mem.Allocator, r: *Runner, asked: What) !??npmm.Wanted {
    const what: What = .{ .hook = npmm.op, .file = asked.file, .src = asked.src };
    const reply = try r.request(try pluginm.encode(a, .{ .op = npmm.op }), "", what) orelse return null;
    if (try r.failure(reply, "", what)) return null;
    const v = std.json.parseFromSliceLeaky(std.json.Value, a, reply, .{}) catch .null;
    return npmm.wantedOf(a, v) catch |e| {
        if (e == error.OutOfMemory) return error.OutOfMemory;
        try r.tell(what, "PLUGIN RUNNER", "{s}", .{"The plugin runner gave a reply to `npm` that is not an npm reply."});
        return null;
    };
}

fn lists(ops: []const []const u8, op: []const u8) bool {
    for (ops) |known| if (std.mem.eql(u8, known, op)) return true;
    return false;
}

/// The reply of the request `op` of `Build.roc`. Null after a message.
fn askValue(comptime T: type, a: std.mem.Allocator, r: *Runner, what: What) !?T {
    const reply = try r.request(try pluginm.encode(a, .{ .op = what.hook }), "", what) orelse return null;
    if (try r.failure(reply, "", what)) return null;
    return pluginm.decode(T, a, reply) catch {
        try r.tell(what, "PLUGIN RUNNER", "The {s} gave a reply to `{s}` that boink cannot read:\n\n    {s}", .{ r.who, what.hook, reply[0..@min(reply.len, 200)] });
        return null;
    };
}

/// The `server` of `Build.roc`, checked (`SERVER FILE`, `SERVER PATH`). Null after a message;
/// the value is null when there is no server.
fn loadServer(a: std.mem.Allocator, io: Io, r: *Runner, app_dir: []const u8, asked: What, web: pluginm.Web) !??projectm.Server {
    const what: What = .{ .hook = pluginm.server_op, .file = asked.file, .src = asked.src };
    const got = try askValue(pluginm.ServerReply, a, r, what) orelse return null;
    if (got.file.len == 0) return @as(?projectm.Server, null);
    const at = fieldAt(what.src, "server:");
    if (try projectm.appFileProblem(a, io, app_dir, got.file, "The server file", "server.roc")) |msg| {
        try tellAt(a, r.err, what, at, "SERVER FILE", msg);
        return null;
    }
    if (!got.all) for (got.paths) |prefix| {
        if (try projectm.prefixProblem(a, prefix, web.base)) |msg| {
            try tellAt(a, r.err, what, at, "SERVER PATH", msg);
            return null;
        }
    };
    if (try projectm.outputProblem(a, got.output, web.path)) |msg| {
        try tellAt(a, r.err, what, at, "SERVER PATH", msg);
        return null;
    }
    return @as(?projectm.Server, .{ .file = got.file, .prefixes = if (got.all) null else got.paths, .env = got.env, .output = got.output });
}

/// The `apps` of `Build.roc`, each a Roc app file of the project (`PROJECT APP`). Null after a
/// message.
fn loadApps(a: std.mem.Allocator, io: Io, r: *Runner, app_dir: []const u8, asked: What) !?[]const []const u8 {
    const what: What = .{ .hook = pluginm.apps_op, .file = asked.file, .src = asked.src };
    const got = try askValue(pluginm.AppsReply, a, r, what) orelse return null;
    for (got.apps) |app| if (try projectm.appFileProblem(a, io, app_dir, app, "The entry of `apps`", "shop/app.roc")) |msg| {
        try tellAt(a, r.err, what, fieldAt(what.src, "apps:"), "PROJECT APP", msg);
        return null;
    };
    return got.apps;
}

/// The `macos` of `Build.roc`, checked (`MACOS BUNDLE`). Null after a message.
fn loadMacos(a: std.mem.Allocator, r: *Runner, asked: What) !?macappm.Bundle {
    const what: What = .{ .hook = pluginm.macos_op, .file = asked.file, .src = asked.src };
    const got = try askValue(pluginm.MacosReply, a, r, what) orelse return null;
    var bundle: macappm.Bundle = .{ .document_types = got.documents, .plain_http = got.plain_http, .dock_icon = got.dock_icon };
    if (got.sandboxed) bundle.sandbox = got.entitlements;
    for (got.texts) |t| inline for (macappm.Bundle.text_fields) |field| {
        if (std.mem.eql(u8, t.key, field)) @field(bundle, field) = t.value;
    };
    if (try macappm.bundleProblem(a, bundle)) |p| {
        try tellAt(a, r.err, what, callAt(what.src, p.call), "MACOS BUNDLE", p.text);
        return null;
    }
    return bundle;
}

/// The place of the builder call `.name(` of `macos` for a message: the first after the field
/// `macos:`, else the first of the file, else the field.
fn callAt(src: []const u8, name: []const u8) usize {
    var buf: [32]u8 = undefined;
    const call = std.fmt.bufPrint(&buf, ".{s}(", .{name}) catch unreachable;
    const field = fieldAt(src, "macos:");
    return std.mem.indexOfPos(u8, src, field, call) orelse std.mem.indexOf(u8, src, call) orelse field;
}

/// Add the message `text` at `at` of the file of `what`.
fn tellAt(a: std.mem.Allocator, err: *std.ArrayList(u8), what: What, at: usize, title: []const u8, text: []const u8) !void {
    var d: diagm.Diag = .{ .gpa = a, .file = what.file, .src = what.src };
    if (d.report(at, title, "{s}", .{text}) == error.OutOfMemory) return error.OutOfMemory;
    try err.appendSlice(a, d.out.items);
}

/// The place of the field `name` (`server:`) of `Build.roc` for a message: the first line that
/// starts with it or has it after a `{` or a `,`; else the line of `build =`, else the start.
pub fn fieldAt(src: []const u8, name: []const u8) usize {
    var at: usize = 0;
    var fallback: usize = 0;
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |l| : (at += l.len + 1) {
        var from: usize = 0;
        while (std.mem.indexOfPos(u8, l, from, name)) |k| : (from = k + 1) {
            const before = std.mem.trimEnd(u8, l[0..k], " \t");
            if (before.len == 0 or before[before.len - 1] == '{' or before[before.len - 1] == ',') return at + k;
        }
        if (fallback == 0 and std.mem.startsWith(u8, l, "build =")) fallback = at;
    }
    return fallback;
}

/// The place of the `web` of `Build.roc` for a message: the first line that names `web:` or
/// `Web.`, else the line of `build =`, else the start.
fn webAt(src: []const u8) usize {
    var at: usize = 0;
    var fallback: usize = 0;
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |l| : (at += l.len + 1) {
        if (std.mem.indexOf(u8, l, "Web.") != null or std.mem.indexOf(u8, l, "web:") != null)
            return at + (std.mem.indexOfNone(u8, l, " \t") orelse 0);
        if (fallback == 0 and std.mem.startsWith(u8, l, "build =")) fallback = at;
    }
    return fallback;
}

/// A message at the `web` of the `Build.roc` of `app_dir`.
pub fn webError(a: std.mem.Allocator, io: Io, err: *std.ArrayList(u8), app_dir: []const u8, title: []const u8, text: []const u8) !void {
    const path = try std.fs.path.join(a, &.{ app_dir, build_file });
    const src = Io.Dir.cwd().readFileAlloc(io, path, a, .limited(16 << 20)) catch "";
    var d: diagm.Diag = .{ .gpa = a, .file = path, .src = src };
    if (d.report(webAt(src), title, "{s}", .{text}) == error.OutOfMemory) return error.OutOfMemory;
    try err.appendSlice(a, d.out.items);
}

fn configError(a: std.mem.Allocator, err: *std.ArrayList(u8), build_path: []const u8, build_src: []const u8, name: []const u8, text: []const u8) !void {
    var d: diagm.Diag = .{ .gpa = a, .file = build_path, .src = build_src };
    if (d.report(useAt(build_src, name), "PLUGIN CONFIG", "The plugin `{s}` refused its options:\n\n    {s}", .{ name, text }) == error.OutOfMemory) return error.OutOfMemory;
    try err.appendSlice(a, d.out.items);
}

/// The `sha256` of a file as lowercase hex; null when it cannot be read.
pub fn sha256Hex(a: std.mem.Allocator, io: Io, path: []const u8) !?[]const u8 {
    const bytes = Io.Dir.cwd().readFileAlloc(io, path, a, .limited(1 << 30)) catch return null;
    var sum: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &sum, .{});
    return try std.fmt.allocPrint(a, "{x}", .{&sum});
}

/// The environment of an Exe plugin (design 7): `PATH` and the `BOINK_*` variables only.
/// On Windows also the variables that many programs need to start (`windows_env`; the
/// plugin hosts design, Q4).
pub fn exeEnv(a: std.mem.Allocator, from: ?*const std.process.Environ.Map) !*std.process.Environ.Map {
    const m = try a.create(std.process.Environ.Map);
    m.* = .init(a);
    const src = from orelse return m;
    var it = src.iterator();
    while (it.next()) |e| {
        if (keepVar(builtin.os.tag, e.key_ptr.*)) try m.put(e.key_ptr.*, e.value_ptr.*);
    }
    return m;
}

/// The variables of the environment of an Exe plugin on Windows, besides `BOINK_*`.
const windows_env = [_][]const u8{ "PATH", "SystemRoot", "WINDIR", "TEMP", "TMP", "PATHEXT" };

/// Whether an Exe plugin on `os` gets the variable `name`. Windows names have no case
/// (`Path` is `PATH`).
fn keepVar(os: std.Target.Os.Tag, name: []const u8) bool {
    if (os != .windows) return std.mem.eql(u8, name, "PATH") or std.mem.startsWith(u8, name, "BOINK_");
    if (std.ascii.startsWithIgnoreCase(name, "BOINK_")) return true;
    for (windows_env) |v| if (std.ascii.eqlIgnoreCase(name, v)) return true;
    return false;
}

test "keepVar: PATH and BOINK_* only; on Windows also its five variables, in any case" {
    for ([_][]const u8{ "PATH", "BOINK_PLUGIN_TIMEOUT_MS", "BOINK_" }) |n| try std.testing.expect(keepVar(.linux, n));
    for ([_][]const u8{ "HOME", "Path", "SystemRoot", "TEMP", "boink_x", "PATHX", "XPATH" }) |n| try std.testing.expect(!keepVar(.linux, n));
    for ([_][]const u8{ "PATH", "Path", "BOINK_X", "boink_x", "SystemRoot", "SYSTEMROOT", "windir", "WINDIR", "TEMP", "Tmp", "PATHEXT" }) |n| try std.testing.expect(keepVar(.windows, n));
    for ([_][]const u8{ "HOME", "USERPROFILE", "APPDATA", "ComSpec", "PATHX", "TEMPDIR" }) |n| try std.testing.expect(!keepVar(.windows, n));
    try std.testing.expect(!keepVar(.macos, "TEMP"));
}

/// An Exe plugin of `Build.roc` (P12): its file checked against its pin, started in the
/// staged directory with the small environment, and configured with its options. Null after
/// a message.
fn startExe(a: std.mem.Allocator, io: Io, err: *std.ArrayList(u8), o: Options, build_path: []const u8, build_src: []const u8, info: pluginm.Info, boink: u64) !?struct { runner: *Runner, plugin: pluginm.Transformer } {
    const at = useAt(build_src, info.name);
    const cwd_abs = try std.process.currentPathAlloc(io, a);
    const path = try std.fs.path.resolveAlloc(a, &.{ cwd_abs, o.app_dir, info.path });
    const got = try sha256Hex(a, io, path) orelse {
        var d: diagm.Diag = .{ .gpa = a, .file = build_path, .src = build_src };
        if (d.report(at, "PLUGIN EXE", "The Exe plugin `{s}` has no file `{s}` (from the app directory).", .{ info.name, info.path }) == error.OutOfMemory) return error.OutOfMemory;
        try err.appendSlice(a, d.out.items);
        return null;
    };
    if (!std.ascii.eqlIgnoreCase(got, info.sha256)) {
        var d: diagm.Diag = .{ .gpa = a, .file = build_path, .src = build_src };
        if (d.report(at, "PLUGIN PIN", "The Exe plugin `{s}` (`{s}`) does not have its pinned `sha256`:\n\n    pinned  {s}\n    file    {s}\n\nboink does not run it. When the change of the file is yours, run `boink plugin pin` to write the new hash into {s}.", .{ info.name, info.path, if (info.sha256.len > 0) info.sha256 else "(none)", got, build_file }) == error.OutOfMemory) return error.OutOfMemory;
        try err.appendSlice(a, d.out.items);
        return null;
    }
    // The working directory: the staged directory of the app.
    const stage_dir = try std.fs.path.resolveAlloc(a, &.{ cwd_abs, o.app_dir, ".boink", o.name });
    try Io.Dir.cwd().createDirPath(io, stage_dir);
    const r = try a.create(Runner);
    r.* = .{ .a = a, .io = io, .err = err, .child = undefined, .limits = o.limits, .app_dir = o.app_dir, .who = try std.fmt.allocPrint(a, "Exe plugin `{s}`", .{info.name}) };
    r.startWith(&.{path}, .{ .cwd = stage_dir, .env = try exeEnv(a, o.env) }) catch |e| {
        try err.print(a, "boink: cannot start the Exe plugin `{s}` ({s}): {s}\n", .{ info.name, path, @errorName(e) });
        return null;
    };
    const what: What = .{ .hook = "configure", .file = build_path, .src = build_src };
    const line = try pluginm.encode(a, pluginm.ConfigureRequest{ .boink = gen.version, .schema = o.schema, .host = hostName(), .dev = o.dev, .options = info.options });
    const reply = try r.request(line, info.name, what) orelse return null;
    const c = pluginm.decode(pluginm.Configured, a, reply) catch {
        if (!try r.failure(reply, info.name, what)) try r.tell(what, "PLUGIN RUNNER", "The {s} gave a reply to `configure` that is not a configure reply:\n\n    {s}", .{ r.who, reply[0..@min(reply.len, 200)] });
        r.finish();
        return null;
    };
    if (!c.ok or c.plugins.len != 1) {
        if (!c.ok) {
            try configError(a, err, build_path, build_src, info.name, c.@"error" orelse "");
        } else try r.tell(what, "PLUGIN RUNNER", "The {s} listed {d} plugins in its reply to `configure`; an Exe plugin lists one.", .{ r.who, c.plugins.len });
        r.finish();
        return null;
    }
    const me = c.plugins[0];
    const b = try a.create(Bound);
    // Requests name the plugin of `Build.roc`; the program's own name is not used.
    b.* = .{ .runner = r, .name = info.name };
    const ident = try std.fmt.allocPrint(a, "{s} {s} {x}", .{ got, info.options, boink });
    return .{ .runner = r, .plugin = transformer(b, .{ .name = info.name, .version = me.version, .kind = .exe, .claims = me.claims, .virtual = me.virtual, .folders = me.folders, .sources = me.sources, .tools = me.tools, .ident = ident }, me.hooks) };
}

/// An `Exe` entry or a tool of `Build.roc` as text: its `path` value, and the place of its
/// `sha256` value (between the quotes).
pub const PinSite = struct { path: []const u8, sha_start: usize, sha_end: usize };

/// The pins of `Build.roc` text (`boink plugin pin`), in order. An `Exe` entry: each `Exe(` up to
/// the next entry, with its `path: "..."` and `sha256: "..."`. A tool in the options of a plugin:
/// `toolSites`. One without both is skipped.
pub fn pinSites(a: std.mem.Allocator, src: []const u8) ![]const PinSite {
    var out: std.ArrayList(PinSite) = .empty;
    var p: usize = 0;
    while (std.mem.indexOfPos(u8, src, p, "Exe(")) |at| {
        if (at > 0 and (std.ascii.isAlphanumeric(src[at - 1]) or src[at - 1] == '_')) {
            p = at + 4;
            continue;
        }
        var end = src.len;
        for ([_][]const u8{ "Exe(", "Builtin(", "use(" }) |next| if (std.mem.indexOfPos(u8, src, at + 4, next)) |n| {
            end = @min(end, n);
        };
        const body = src[at..end];
        p = end;
        const path = quoted(body, "path:") orelse continue;
        const sha = quoted(body, "sha256:") orelse continue;
        try out.append(a, .{ .path = body[path[0]..path[1]], .sha_start = at + sha[0], .sha_end = at + sha[1] });
    }
    try toolSites(a, src, &out);
    std.sort.insertion(PinSite, out.items, {}, struct {
        fn less(_: void, x: PinSite, y: PinSite) bool {
            return x.sha_start < y.sha_start;
        }
    }.less);
    return out.items;
}

/// Each record of `src` with a `path: "..."` and a `sha256: "..."` of its own: a tool
/// (packages/plugin/BoinkPlugin.roc `Tool`), as an option of a plugin gives it. The record of a
/// tag, as `Exe({ .. })`, is none.
fn toolSites(a: std.mem.Allocator, src: []const u8, out: *std.ArrayList(PinSite)) !void {
    const Record = struct { of_tag: bool, path: ?[2]usize = null, sha: ?[2]usize = null };
    var open: std.ArrayList(Record) = .empty;
    var before: u8 = 0; // the last byte that is no space
    var p: usize = 0;
    while (p < src.len) : (p += 1) {
        const c = src[p];
        switch (c) {
            ' ', '\t', '\r', '\n' => continue,
            '#' => {
                p = std.mem.indexOfScalarPos(u8, src, p, '\n') orelse return;
                continue;
            },
            '"' => p = std.mem.indexOfScalarPos(u8, src, p + 1, '"') orelse return,
            '{' => try open.append(a, .{ .of_tag = before == '(' }),
            '}' => if (open.pop()) |r| if (!r.of_tag) if (r.path) |path| if (r.sha) |sha|
                try out.append(a, .{ .path = src[path[0]..path[1]], .sha_start = sha[0], .sha_end = sha[1] }),
            else => if (open.items.len > 0 and !std.ascii.isAlphanumeric(before) and before != '_') {
                const top = &open.items[open.items.len - 1];
                for ([_][]const u8{ "path:", "sha256:" }, [_]*?[2]usize{ &top.path, &top.sha }) |name, place| {
                    if (!std.mem.startsWith(u8, src[p..], name)) continue;
                    if (quoted(src[p..], name)) |q| place.* = .{ p + q[0], p + q[1] };
                }
            },
        }
        before = c;
    }
}

/// The span between the quotes of `key "value"` in `body`.
fn quoted(body: []const u8, name: []const u8) ?[2]usize {
    const k = std.mem.indexOf(u8, body, name) orelse return null;
    const q0 = std.mem.indexOfScalarPos(u8, body, k + name.len, '"') orelse return null;
    if (std.mem.trim(u8, body[k + name.len .. q0], " \t\r\n").len != 0) return null;
    const q1 = std.mem.indexOfScalarPos(u8, body, q0 + 1, '"') orelse return null;
    return .{ q0 + 1, q1 };
}

/// `boink plugin pin`: write the `sha256` of each `Exe` plugin's file into `Build.roc` of
/// `app_dir`. 0 when done, 1 after a message.
pub fn pin(a: std.mem.Allocator, io: Io, err: *std.ArrayList(u8), out: *std.ArrayList(u8), app_dir: []const u8) !u8 {
    const build_path = try std.fs.path.join(a, &.{ app_dir, build_file });
    const src = Io.Dir.cwd().readFileAlloc(io, build_path, a, .limited(16 << 20)) catch |e| {
        try err.print(a, "boink plugin pin: cannot read {s}: {s}\n", .{ build_path, @errorName(e) });
        return 1;
    };
    var text: std.ArrayList(u8) = .empty;
    var from: usize = 0;
    const sites = try pinSites(a, src);
    for (sites) |site| {
        const file = try std.fs.path.join(a, &.{ app_dir, site.path });
        const h = try sha256Hex(a, io, file) orelse {
            try err.print(a, "boink plugin pin: {s}: no file {s} for a `sha256`\n", .{ build_path, file });
            return 1;
        };
        try text.appendSlice(a, src[from..site.sha_start]);
        try text.appendSlice(a, h);
        from = site.sha_end;
        try out.print(a, "{s}  {s}\n", .{ h, site.path });
    }
    try text.appendSlice(a, src[from..]);
    if (sites.len == 0) try out.print(a, "boink plugin pin: {s} has no Exe plugin and no tool\n", .{build_path});
    if (!std.mem.eql(u8, text.items, src)) try Io.Dir.cwd().writeFile(io, .{ .sub_path = build_path, .data = text.items });
    return 0;
}

/// The place of plugin `name` in `Build.roc`: the first line that has `use(` and the name
/// (in any case, as `Upper.plugin` for `upper`), else the line of `build =`, else the start.
pub fn useAt(src: []const u8, name: []const u8) usize {
    var at: usize = 0;
    var fallback: usize = 0;
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |l| : (at += l.len + 1) {
        if (std.mem.indexOf(u8, l, "use(") != null and std.ascii.findIgnoreCase(l, name) != null)
            return at + (std.mem.indexOfNone(u8, l, " \t") orelse 0);
        // An `Exe` or `Builtin` entry: the line of `name: "<name>"`.
        if (std.mem.indexOf(u8, l, "name:") != null) if (std.mem.indexOf(u8, l, name)) |k| if (k > 0 and l[k - 1] == '"' and k + name.len < l.len and l[k + name.len] == '"')
            return at + (std.mem.indexOfNone(u8, l, " \t") orelse 0);
        if (fallback == 0 and std.mem.startsWith(u8, l, "build =")) fallback = at;
    }
    return fallback;
}

/// The `--opt` of a runner; `speed` is roc's default. `urls` are the URL packages that
/// `Build.roc` and its path packages name (`Sources.urls`).
///
/// Workaround for Roc nightly 12-16: the optimized runner of a plugin that draws Mermaid
/// diagrams (plugins/markdown) ends in a segfault on a flowchart with parallel edges. The rule
/// goes by the diagram package, so it also holds for a plugin that uses plugins/markdown, or
/// a copy of it, under any path. It can go with a Roc pin on which the case `mmd-edges` of
/// tests/plugin/run.sh passes with `speed`.
fn runnerOpt(urls: []const []const u8) []const u8 {
    for (urls) |url| if (std.mem.indexOf(u8, url, "/mermaid-diagram/") != null) return "--opt=dev";
    return "--opt=speed";
}

test "runnerOpt: dev for the runner of plugins/markdown, under any path, speed for another" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const diagram = "https://example.com/mermaid-diagram/releases/download/0.1.0/x.tar.zst";
    // A plugin of the app that uses the markdown plugin in another directory.
    try tmp.dir.createDirPath(io, "app");
    try tmp.dir.createDirPath(io, "wrap");
    try tmp.dir.createDirPath(io, "vendor/md");
    try tmp.dir.writeFile(io, .{ .sub_path = "wrap/main.roc", .data = "package [Wrap] { md: \"../vendor/md/main.roc\" }\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "vendor/md/main.roc", .data = "package [Markdown] { diagram: \"" ++ diagram ++ "\" }\n" });
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}/app", .{tmp.sub_path});

    const wrapped = try sources(a, io, app_dir, "app [build] { w: \"../wrap/main.roc\" }\n");
    try std.testing.expectEqualStrings("--opt=dev", runnerOpt(wrapped.urls));
    const other = try sources(a, io, app_dir, "app [build] { p: \"https://example.com/plugin/releases/download/1/y.tar.zst\" }\n");
    try std.testing.expectEqualStrings("--opt=speed", runnerOpt(other.urls));
}

/// The runner of `Build.roc` from the store, built when its key is new. Null after a message.
fn buildRunner(a: std.mem.Allocator, io: Io, err: *std.ArrayList(u8), o: Options, build_path: []const u8, build_src: []const u8, boink: u64) !?[]const u8 {
    const locs = try headerLocations(a, build_src);
    const target = roc_targetm.host() orelse {
        try err.print(a, "boink: the plugin runner has no host for {s} {s}\n", .{ @tagName(builtin.os.tag), @tagName(builtin.cpu.arch) });
        return null;
    };
    // The platform host must be there before roc links against it.
    for (locs) |loc| if (!isUrl(loc) and std.mem.endsWith(u8, loc, "platforms/plugin/main.roc")) {
        const platform_dir = try std.fs.path.resolve(a, &.{ o.app_dir, std.fs.path.dirname(loc) orelse "." });
        const host = try roc_targetm.hostPath(a, platform_dir, target);
        Io.Dir.cwd().access(io, host, .{}) catch {
            try err.print(a, "boink: {s}: the plugin platform has no host {s} (run `zig build plugin-host`)\n", .{ build_path, host });
            return null;
        };
    };
    const ver = limitm.run(a, io, .{ .name = "`roc version`", .kind = .roc, .file = build_path }, .{ .argv = &.{ o.roc, "version" } }) catch |e| {
        try err.print(a, "boink: cannot run {s}: {s}\n", .{ o.roc, @errorName(e) });
        return null;
    };
    if (!(ver.term == .exited and ver.term.exited == 0 and ver.stdout.len > 0)) {
        try err.print(a, "{s}boink: `{s} version` gave no version ({f})\n", .{ ver.stderr, o.roc, ver.term });
        return null;
    }
    const got = try sources(a, io, o.app_dir, build_src);
    if (got.refusal) |r| {
        try r.write(a, err);
        return null;
    }
    const k = try key(a, io, build_src, got, ver.stdout, boink);
    const dir = try std.fmt.allocPrint(a, "{s}/.boink/{s}/runner/{x:0>16}", .{ o.app_dir, o.name, k });
    const exe = try std.fs.path.join(a, &.{ dir, try roc_targetm.runnerName(a, target) });
    if (Io.Dir.cwd().access(io, exe, .{})) |_| return exe else |_| {}
    if (!o.build) {
        try err.print(a, "boink: the plugin runner of {s} is not built yet (the key {x:0>16} is new)\n", .{ build_path, k });
        return error.RunnerNotBuilt;
    }
    // The key holds each URL, so a runner that is there passed this check when it was built.
    if (try urlRefusal(a, io, err, o, build_path, got.urls)) return null;
    try Io.Dir.cwd().createDirPath(io, dir);
    // One build of a key at a time: a second boink waits here, then finds the runner. The
    // lock goes with the process (as the stage lock, main.zig `stage`).
    _ = try Io.Dir.cwd().createFile(io, try std.fs.path.join(a, &.{ dir, "lock" }), .{ .lock = .exclusive, .truncate = false });
    if (Io.Dir.cwd().access(io, exe, .{})) |_| return exe else |_| {}
    // With the suffix of the target: roc then writes the file with this name on each system.
    const tmp = try std.fs.path.join(a, &.{ dir, try std.mem.concat(a, u8, &.{ "runner-part", target.exe_suffix }) });
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(a, &.{ o.roc, "build", "--specialize=yes", runnerOpt(got.urls), try roc_targetm.targetArg(a, target), try std.fmt.allocPrint(a, "--output={s}", .{try rocPath(a, tmp)}), try rocPath(a, build_path) });
    const res = crashm.again(a, io, .{ .name = "`roc build` of the plugin runner", .kind = .roc, .file = build_path, .hint = try loopHint(a, build_src) }, &argv, 2) catch |e| {
        try err.print(a, "boink: cannot run {s}: {s}\n", .{ o.roc, @errorName(e) });
        return null;
    };
    // roc exits 2 when it has warnings only, as for `roc check`: the runner is built, and
    // the warnings are shown. With errors, roc may still write a program (each error a
    // crash at run time): that is no runner.
    const code: u8 = if (res.term == .exited) res.term.exited else 1;
    const report = try std.mem.concat(a, u8, &.{ res.stdout, res.stderr });
    const warned = code == 2 and devm.errorsIn(report) == 0;
    const ok = (code == 0 or warned) and devm.errorCount(report) != null and if (Io.Dir.cwd().access(io, tmp, .{})) |_| true else |_| false;
    if (warned) {
        try err.appendSlice(a, res.stdout);
        try err.appendSlice(a, res.stderr);
    }
    if (!ok) {
        Io.Dir.cwd().deleteFile(io, tmp) catch {};
        // roc's report as it is: its places are Build.roc and the plugins' own files.
        try err.appendSlice(a, res.stdout);
        try err.appendSlice(a, res.stderr);
        const why = if (std.mem.trim(u8, report, " \r\n").len > 0) "roc's report is above" else try std.fmt.allocPrint(a, "roc printed nothing, {f}", .{res.term});
        try err.print(a, "boink: the plugin runner did not build from {s} ({s})\n", .{ build_path, why });
        return null;
    }
    renameRetry(io, tmp, exe, if (builtin.os.tag == .windows) 2000 else 0) catch |e| {
        try err.print(a, "boink: cannot rename the new plugin runner {s} to {s}: {s}\n", .{ tmp, exe, @errorName(e) });
        return null;
    };
    return exe;
}

/// A path as roc takes it: with no `\\?\` prefix, which roc fails on (Windows, Talon 0.0.5).
/// `\\?\C:\x` is `C:\x`; `\\?\UNC\host\share` is `\\host\share`. Other paths are as they are.
pub fn rocPath(a: std.mem.Allocator, path: []const u8) ![]const u8 {
    const nt = "\\\\?\\";
    if (!std.mem.startsWith(u8, path, nt)) return path;
    const rest = path[nt.len..];
    if (std.ascii.startsWithIgnoreCase(rest, "UNC\\")) return std.mem.concat(a, u8, &.{ "\\\\", rest["UNC\\".len..] });
    return rest;
}

/// A program path as Windows' CreateProcessW takes it past MAX_PATH (260): an absolute
/// `C:\x` is `\\?\C:\x` and `\\host\share` is `\\?\UNC\host\share`. Other paths (relative,
/// with a prefix already) are as they are. Never for roc (`rocPath`).
pub fn spawnPath(a: std.mem.Allocator, path: []const u8) ![]const u8 {
    const is_drive = path.len >= 3 and std.ascii.isAlphabetic(path[0]) and path[1] == ':' and path[2] == '\\';
    if (is_drive) return std.mem.concat(a, u8, &.{ "\\\\?\\", path });
    const is_unc = std.mem.startsWith(u8, path, "\\\\") and path.len > 2 and path[2] != '?' and path[2] != '.';
    if (is_unc) return std.mem.concat(a, u8, &.{ "\\\\?\\UNC\\", path[2..] });
    return path;
}

test "spawnPath: \\\\?\\ before an absolute Windows path" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("\\\\?\\C:\\app\\.boink\\runner.exe", try spawnPath(a, "C:\\app\\.boink\\runner.exe"));
    try std.testing.expectEqualStrings("\\\\?\\UNC\\host\\share\\runner.exe", try spawnPath(a, "\\\\host\\share\\runner.exe"));
    for ([_][]const u8{ "\\\\?\\C:\\x.exe", "\\\\.\\pipe", "app\\x.exe", "C:x.exe", "\\x.exe" }) |p|
        try std.testing.expectEqualStrings(p, try spawnPath(a, p));
    try std.testing.expectEqualStrings("C:\\a\\b", try rocPath(a, try spawnPath(a, "C:\\a\\b")));
}

/// Renames the file `from` to `to`. A virus scanner on Windows can hold a new program for a
/// short time: an `AccessDenied` or a `FileBusy` (Zig's name of a sharing violation, after
/// its own short retries) is tried again every 50 ms for up to `wait_ms`.
fn renameRetry(io: Io, from: []const u8, to: []const u8, wait_ms: u32) !void {
    var waited: u32 = 0;
    while (true) {
        if (Io.Dir.rename(Io.Dir.cwd(), from, Io.Dir.cwd(), to, io)) |_| return else |e| switch (e) {
            error.AccessDenied, error.FileBusy => if (waited >= wait_ms) return e,
            else => return e,
        }
        try io.sleep(.fromMilliseconds(50), .awake);
        waited += 50;
    }
}

test "rocPath: no \\\\?\\ prefix" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("C:\\app\\Build.roc", try rocPath(a, "\\\\?\\C:\\app\\Build.roc"));
    try std.testing.expectEqualStrings("\\\\host\\share\\app", try rocPath(a, "\\\\?\\UNC\\host\\share\\app"));
    try std.testing.expectEqualStrings("\\\\host\\share\\app", try rocPath(a, "\\\\?\\unc\\host\\share\\app"));
    for ([_][]const u8{ "C:\\app\\Build.roc", "\\\\host\\share", "app/Build.roc", "/a/Build.roc", "\\\\.\\pipe" }) |p|
        try std.testing.expectEqualStrings(p, try rocPath(a, p));
}

test "renameRetry: a rename, and an error that does not wait" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = "runner-part", .data = "x" });
    const from = try std.fs.path.join(a, &.{ dir, "runner-part" });
    const to = try std.fs.path.join(a, &.{ dir, "runner" });
    try renameRetry(io, from, to, 2000);
    try std.testing.expectEqualStrings("x", try tmp.dir.readFileAlloc(io, "runner", a, .limited(10)));
    // A file that is not there is no AccessDenied: no wait, the error.
    try std.testing.expectError(error.FileNotFound, renameRetry(io, from, to, 2000));
}

test "headerLocations: the platform and the packages of an app header" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try headerLocations(a, "app [plugins] {\n\tpf: platform \"../p/main.roc\",\n\t# \"not this\"\n\tup: \"plugins/up/main.roc\",\n\tmd: \"https://x.org/h.tar.zst\",\n}\nx = \"y\"\n");
    try std.testing.expectEqual(@as(usize, 3), got.len);
    try std.testing.expectEqualStrings("../p/main.roc", got[0]);
    try std.testing.expectEqualStrings("plugins/up/main.roc", got[1]);
    try std.testing.expect(isUrl(got[2]));
    try std.testing.expectEqual(@as(usize, 0), (try headerLocations(a, "x = 1\n")).len);
    // A compiler pin is no location (B5).
    try std.testing.expectEqual(@as(usize, 1), (try headerLocations(a, "app [main] { roc: \"nightly-2026-12-31-c54e76d\", pf: platform \"p.roc\" }\n")).len);
}

test "pinSites: the path and the sha256 place of each Exe entry" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src = "build = Build.{ plugins: [\n\tBoinkPlugin.use(Upper.plugin, {}),\n\tExe({ name: \"x\", path: \"tools/x.sh\", sha256: \"old\", options: [] }),\n\tExe(\n\t\t{\n\t\t\tname: \"y\",\n\t\t\tpath: \"y\",\n\t\t\tsha256: \"\",\n\t\t},\n\t),\n\tMyExe({ path: \"no\", sha256: \"no\" }),\n]\n";
    const got = try pinSites(a, src);
    try std.testing.expectEqual(@as(usize, 2), got.len);
    try std.testing.expectEqualStrings("tools/x.sh", got[0].path);
    try std.testing.expectEqualStrings("old", src[got[0].sha_start..got[0].sha_end]);
    try std.testing.expectEqualStrings("y", got[1].path);
    try std.testing.expectEqual(got[1].sha_start, got[1].sha_end);
}

test "pinSites: a tool in the options of a plugin, between Exe entries" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src = "plugins: [\n\tExe({ name: \"x\", path: \"x.sh\", sha256: \"1\" }),\n\t# { path: \"no\", sha256: \"no\" }\n\tBoinkPlugin.use(Art.plugin, { path: \"art\", bc7: { path: \"tools/bc7\", sha256: \"\" }, others: [{ sha256: \"3\", my_path: \"no\", path: \"b\" }] }),\n\tExe({ name: \"y\", path: \"y.sh\", sha256: \"4\" }),\n]\n";
    const got = try pinSites(arena.allocator(), src);
    const want = [_][2][]const u8{ .{ "x.sh", "1" }, .{ "tools/bc7", "" }, .{ "b", "3" }, .{ "y.sh", "4" } };
    try std.testing.expectEqual(want.len, got.len);
    for (want, got) |w, g| {
        try std.testing.expectEqualStrings(w[0], g.path);
        try std.testing.expectEqualStrings(w[1], src[g.sha_start..g.sha_end]);
    }
}

test "useAt: an Exe entry at its name line" {
    const src = "build = Build.{ plugins: [\n\tExe(\n\t\t{\n\t\t\tname: \"icons\",\n\t\t\tpath: \"icons-x\",\n";
    try std.testing.expectEqual(std.mem.indexOf(u8, src, "name: \"icons\"").?, useAt(src, "icons"));
}

test "useAt: the line of the plugin's use, else the list" {
    const src = "app [build] { up: \"u\" }\nbuild =\n\tBuild.{ plugins: [\n\t\tBoinkPlugin.use(Upper.plugin, {}),\n\t] }\n";
    try std.testing.expectEqual(std.mem.indexOf(u8, src, "BoinkPlugin.use").?, useAt(src, "upper"));
    try std.testing.expectEqual(std.mem.indexOf(u8, src, "build =").?, useAt(src, "other"));
}
test "fieldAt: the line of the field, else build =" {
    const src = "app [build] {}\nbuild = Build.{\n\t# the server: below\n\tweb: Web.site(\"observer:\"),\n\tserver: Server.roc(\"s.roc\"),\n}\n";
    try std.testing.expectEqual(std.mem.indexOf(u8, src, "server: Server").?, fieldAt(src, "server:"));
    const one = "app [build] {}\nbuild = Build.{ apps: [] }\n";
    try std.testing.expectEqual(std.mem.indexOf(u8, one, "apps:").?, fieldAt(one, "apps:"));
    try std.testing.expectEqual(std.mem.indexOf(u8, one, "build =").?, fieldAt(one, "server:"));
}

test "loadMacos: callAt is the builder call of macos, else the field" {
    const src = "app [build] {}\nother = Server.none.id(\"x\")\nbuild = Build.{\n\tmacos: MacBundle.none\n\t\t.id(\"notes\"),\n}\n";
    try std.testing.expectEqual(std.mem.lastIndexOf(u8, src, ".id(").?, callAt(src, "id"));
    try std.testing.expectEqual(std.mem.indexOf(u8, src, "macos:").?, callAt(src, "name"));
    const apart = "bundle = MacBundle.none.name(\"\")\nbuild = Build.{ macos: bundle }\n";
    try std.testing.expectEqual(std.mem.indexOf(u8, apart, ".name(").?, callAt(apart, "name"));
}

test "webAt: the line of the web field, else build =" {
    const src = "app [build] {}\nbuild = Build.{\n\tplugins: [],\n\tweb: Web.site(\"dist\").base(\"docs\"),\n}\n";
    try std.testing.expectEqual(std.mem.indexOf(u8, src, "web:").?, webAt(src));
    const bare = "app [build] {}\nbuild = Build.{}\n";
    try std.testing.expectEqual(std.mem.indexOf(u8, bare, "build =").?, webAt(bare));
}

/// `src` with CRLF line ends, as an editor on Windows can write `Build.roc`.
fn crlf(a: std.mem.Allocator, src: []const u8) ![]const u8 {
    return std.mem.replaceOwned(u8, a, src, "\n", "\r\n");
}

test "the Build.roc scanners: CRLF line ends give the same results" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const header = "# A comment \"x\"\napp [plugins] {\n\tpf: platform \"../p/main.roc\",\n\t# \"not this\"\n\tup: \"plugins/up/main.roc\",\n\troc: \"nightly-1\",\n}\nx = \"y\"\n";
    const pf = "platform \"\"\n\trequires { build : Build }\n\tpackages {\n\t\tplugin: \"../p/main.roc\", # \"no\"\n\t}\n";
    for ([_][]const u8{ header, pf }) |lf| {
        const want = try headerLocations(a, lf);
        const got = try headerLocations(a, try crlf(a, lf));
        try std.testing.expect(want.len > 0);
        try std.testing.expectEqual(want.len, got.len);
        for (want, got) |w, g| try std.testing.expectEqualStrings(w, g);
    }
    const pins = try crlf(a, "build = Build.{ plugins: [\n\tExe({ name: \"x\", path: \"tools/x.sh\", sha256: \"old\" }),\n\tExe(\n\t\t{\n\t\t\tname: \"y\",\n\t\t\tpath:\n\t\t\t\t\"y\",\n\t\t\tsha256:\n\t\t\t\t\"abc\",\n\t\t},\n\t),\n]\n");
    const sites = try pinSites(a, pins);
    try std.testing.expectEqual(@as(usize, 2), sites.len);
    try std.testing.expectEqualStrings("tools/x.sh", sites[0].path);
    try std.testing.expectEqualStrings("old", pins[sites[0].sha_start..sites[0].sha_end]);
    try std.testing.expectEqualStrings("y", sites[1].path);
    try std.testing.expectEqualStrings("abc", pins[sites[1].sha_start..sites[1].sha_end]);
    const src = try crlf(a, "app [build] { up: \"u\" }\nbuild =\n\tBuild.{ plugins: [\n\t\tBoinkPlugin.use(Upper.plugin, {}),\n\t\tExe({\n\t\t\tname: \"icons\",\n\t\t}),\n\t],\n\tweb: Web.site(\"dist\"),\n}\n");
    try std.testing.expectEqual(std.mem.indexOf(u8, src, "BoinkPlugin.use").?, useAt(src, "upper"));
    try std.testing.expectEqual(std.mem.indexOf(u8, src, "name: \"icons\"").?, useAt(src, "icons"));
    try std.testing.expectEqual(std.mem.indexOf(u8, src, "build =").?, useAt(src, "other"));
    try std.testing.expectEqual(std.mem.indexOf(u8, src, "web:").?, webAt(src));
    const bare = try crlf(a, "app [build] {}\nbuild = Build.{}\n");
    try std.testing.expectEqual(std.mem.indexOf(u8, bare, "build =").?, webAt(bare));
}

test "headerLocations: a package and a platform header" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const pkg = try headerLocations(a, "## An app {\"x\"}\npackage\n\t[Up]\n\t{\n\t\tmd: \"../md/main.roc\",\n\t\troc: \"nightly-1\",\n\t}\n");
    try std.testing.expectEqual(@as(usize, 1), pkg.len);
    try std.testing.expectEqualStrings("../md/main.roc", pkg[0]);
    const pf = try headerLocations(a, "platform \"\"\n\trequires { build : Build }\n\texposes []\n\tpackages {\n\t\tplugin: \"../p/main.roc\",\n\t}\n\tprovides {\n\t\t\"sym\": main!,\n\t}\n");
    try std.testing.expectEqual(@as(usize, 1), pf.len);
    try std.testing.expectEqualStrings("../p/main.roc", pf[0]);
    try std.testing.expectEqual(@as(usize, 0), (try headerLocations(a, "Up :: [].{ x = \"app {\" }\n")).len);
}

test "key: changes with Build.roc, roc, boink, and each file that the build reads; not with other files" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}/app", .{tmp.sub_path});
    for ([_][]const u8{ "app", "up", "deep", "deeper" }) |d| try tmp.dir.createDirPath(io, d);
    const files = [_][2][]const u8{
        .{ "up/main.roc", "package [Up] { deep: \"../deep/main.roc\" }\n" },
        .{ "up/Up.roc", "import \"words.txt\" as words : Str\nUp :: [].{}\n" },
        .{ "deep/main.roc", "package [Deep] { deeper: \"../deeper/main.roc\", up: \"../up/main.roc\" }\n" },
        .{ "deeper/main.roc", "package [D] {}\n" },
        .{ "up/words.txt", "a" },
        .{ "app/Helper.roc", "import Other\nHelper :: [].{}\n" },
        .{ "app/Other.roc", "Other :: [].{}\n" },
        .{ "app/app.roc", "app [main] {}\n" },
    };
    for (files) |f| try tmp.dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
    const src = "app [build] { up: \"../up/main.roc\" }\nimport up.Up\nimport Helper\nbuild = Build.{}\n";
    const keyOf = struct {
        fn f(al: std.mem.Allocator, at: []const u8, b: []const u8, roc: []const u8, boink: u64) !u64 {
            const got = try sources(al, std.testing.io, at, b);
            try std.testing.expect(got.refusal == null);
            return key(al, std.testing.io, b, got, roc, boink);
        }
    }.f;
    const k0 = try keyOf(a, dir, src, "roc 1", 1);
    try std.testing.expectEqual(k0, try keyOf(a, dir, src, "roc 1", 1));
    try std.testing.expect(k0 != try keyOf(a, dir, src ++ "\n", "roc 1", 1));
    try std.testing.expect(k0 != try keyOf(a, dir, src, "roc 2", 1));
    try std.testing.expect(k0 != try keyOf(a, dir, src, "roc 1", 2));
    // The app's own code that `Build.roc` does not import is no part of the runner.
    try tmp.dir.writeFile(io, .{ .sub_path = "app/app.roc", .data = "app [main] {}\n# x\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "up/notes.txt", .data = "x" });
    try std.testing.expectEqual(k0, try keyOf(a, dir, src, "roc 1", 1));
    // A package of a package of a package, an imported file, an imported module of a module.
    var last = k0;
    for ([_][]const u8{ "up/Up.roc", "deeper/main.roc", "up/words.txt", "app/Other.roc" }) |f| {
        const had = try tmp.dir.readFileAlloc(io, f, a, .limited(1 << 16));
        try tmp.dir.writeFile(io, .{ .sub_path = f, .data = try std.mem.concat(a, u8, &.{ had, "\n" }) });
        const k = try keyOf(a, dir, src, "roc 1", 1);
        try std.testing.expect(k != last);
        last = k;
    }
}

test "sources: a package imports files of its own directory only" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}/app", .{tmp.sub_path});
    for ([_][]const u8{ "app", "up/sub" }) |d| try tmp.dir.createDirPath(io, d);
    for ([_][2][]const u8{
        .{ "up/main.roc", "package [Up] {}\n" },
        .{ "up/words.txt", "w" },
        .{ "words.txt", "secret" },
        .{ "up/sub/X.roc", "import \"../words.txt\" as w : Str\n" },
    }) |f| try tmp.dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
    const src = "app [build] { up: \"../up/main.roc\" }\n";
    const good = try sources(a, io, dir, src);
    try std.testing.expect(good.refusal == null);
    try tmp.dir.writeFile(io, .{ .sub_path = "up/Up.roc", .data = "# x\nimport \"../words.txt\" as w : Str\n" });
    const bad = try sources(a, io, dir, src);
    var err: std.ArrayList(u8) = .empty;
    try bad.refusal.?.write(a, &err);
    try std.testing.expect(std.mem.indexOf(u8, err.items, "up/Up.roc:2:1") != null);
    try std.testing.expect(std.mem.indexOf(u8, err.items, "The package `../up/main.roc` imports the file `../words.txt` in Up.roc. That path is not inside the package directory") != null);
    // The key does not read the refused file: it is not in the list.
    for (bad.files) |f| try std.testing.expect(!std.mem.endsWith(u8, f.name, "../words.txt") or std.mem.indexOf(u8, f.path, "/up/words.txt") != null);
    // A module that is a link out of the package is not read; a link to a directory is refused.
    try tmp.dir.deleteFile(io, "up/Up.roc");
    try tmp.dir.symLink(io, "../words.txt", "up/Out.roc", .{});
    const out = try sources(a, io, dir, src);
    try std.testing.expect(std.mem.indexOf(u8, out.refusal.?.text, "leaves the package directory") != null);
    for (out.files) |f| try std.testing.expect(!std.mem.eql(u8, f.name, "Out.roc"));
    try tmp.dir.deleteFile(io, "up/Out.roc");
    try tmp.dir.symLink(io, "sub", "up/Again", .{});
    try std.testing.expect(std.mem.indexOf(u8, (try sources(a, io, dir, src)).refusal.?.text, "the link `Again` to a directory") != null);
}

test "urlRefusal: the packages of a URL in roc's cache" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const top = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    var env = std.process.Environ.Map.init(a);
    try env.put("XDG_CACHE_HOME", top);
    for ([_][]const u8{ "roc/packages/Aaa/inner", "roc/packages/Bbb", "outside" }) |d| try tmp.dir.createDirPath(io, d);
    for ([_][2][]const u8{
        .{ "roc/packages/Aaa/main.roc", "package [A] { inner: \"inner/main.roc\" }\n" },
        .{ "roc/packages/Aaa/inner/main.roc", "package [I] { b: \"https://h/x-Bbb.tar.zst\" }\n" },
        .{ "roc/packages/Aaa/in.txt", "i" },
        .{ "roc/packages/Aaa/A.roc", "import \"in.txt\" as i : Str\n" },
        .{ "roc/packages/Bbb/main.roc", "package [B] {}\n" },
        .{ "outside/main.roc", "package [O] {}\n" },
    }) |f| try tmp.dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
    var err: std.ArrayList(u8) = .empty;
    // Every package is in the cache, so roc (`false`) is not run.
    const o: Options = .{ .roc = "false", .app_dir = top, .name = "app", .schema = "html", .env = &env };
    const urls = [_][]const u8{"https://h/Aaa.tar.zst"};
    try std.testing.expect(!try urlRefusal(a, io, &err, o, "Build.roc", &urls));
    const Case = struct { file: []const u8, data: []const u8, want: []const u8 };
    for ([_]Case{
        .{ .file = "roc/packages/Bbb/B.roc", .data = "import \"../Aaa/in.txt\" as i : Str\n", .want = "The package `https://h/x-Bbb.tar.zst` imports the file `../Aaa/in.txt` in B.roc" },
        .{ .file = "roc/packages/Aaa/inner/I.roc", .data = "import \"../in.txt\" as i : Str\n", .want = "That path is not inside the package directory" },
        .{ .file = "roc/packages/Aaa/inner/main.roc", .data = "package [I] { o: \"../../../../outside/main.roc\" }\n", .want = "names the package `../../../../outside/main.roc`. That path is not inside the package directory" },
        .{ .file = "roc/packages/Aaa/main.roc", .data = "package [A] { o: \"/x/main.roc\" }\n", .want = "That path is an absolute path" },
    }) |c| {
        const had = tmp.dir.readFileAlloc(io, c.file, a, .limited(1000)) catch null;
        try tmp.dir.writeFile(io, .{ .sub_path = c.file, .data = c.data });
        err.clearRetainingCapacity();
        try std.testing.expect(try urlRefusal(a, io, &err, o, "Build.roc", &urls));
        if (std.mem.indexOf(u8, err.items, c.want) == null) {
            std.debug.print("{s}", .{err.items});
            return error.TestUnexpectedResult;
        }
        if (had) |data| try tmp.dir.writeFile(io, .{ .sub_path = c.file, .data = data }) else try tmp.dir.deleteFile(io, c.file);
    }
    // A package that roc does not download.
    err.clearRetainingCapacity();
    if (builtin.os.tag == .windows) return;
    try std.testing.expect(try urlRefusal(a, io, &err, o, "Build.roc", &.{"https://h/Ccc.tar.zst"}));
    try std.testing.expect(std.mem.indexOf(u8, err.items, "roc did not download https://h/Ccc.tar.zst") != null);
}

test "load: BOINK_PLUGIN_ROC is the roc that builds the runner" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const top = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = build_file, .data = "app [build] { plugin: platform \"https://h/Aaa.tar.zst\" }\n" });
    var env = std.process.Environ.Map.init(a);
    var err: std.ArrayList(u8) = .empty;
    const o: Options = .{ .roc = "no-app-roc", .app_dir = top, .name = "app", .schema = "html", .env = &env };
    try std.testing.expectEqual(null, try load(a, io, &err, o));
    try std.testing.expect(std.mem.startsWith(u8, err.items, "boink: cannot run no-app-roc: "));
    try env.put(roc_env, "no-plugin-roc");
    err.clearRetainingCapacity();
    try std.testing.expectEqual(null, try load(a, io, &err, o));
    try std.testing.expect(std.mem.startsWith(u8, err.items, "boink: cannot run no-plugin-roc: "));
}

test "buildId: the hash of the file, read again only when the file changes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const exe = try std.fs.path.join(a, &.{ dir, "boink" });
    const store = try std.fs.path.join(a, &.{ dir, ".boink", "boink-id" });
    try tmp.dir.writeFile(io, .{ .sub_path = "boink", .data = "one" });
    const one = try fileId(a, io, exe, store);
    // The stored hash is used while the file stands.
    const kept = try tmp.dir.readFileAlloc(io, ".boink/boink-id", a, .limited(1 << 16));
    try tmp.dir.writeFile(io, .{ .sub_path = ".boink/boink-id", .data = try std.mem.concat(a, u8, &.{ kept[0 .. kept.len - 16], "0000000000000007" }) });
    try std.testing.expectEqual(@as(u64, 7), try fileId(a, io, exe, store));
    try tmp.dir.writeFile(io, .{ .sub_path = "boink", .data = "other" });
    const other = try fileId(a, io, exe, store);
    try std.testing.expect(other != one and other != 7);
}

/// A runner of the tests: `sh -c SCRIPT` in place of a built runner.
fn testRunner(a: std.mem.Allocator, err: *std.ArrayList(u8), script: []const u8, time_ms: i64) !*Runner {
    const r = try a.create(Runner);
    r.* = .{ .a = a, .io = std.testing.io, .err = err, .child = undefined, .limits = .{ .time_ms = time_ms }, .app_dir = "app" };
    try r.start(&.{ "/bin/sh", "-c", script });
    return r;
}

test "exchange: raw bytes after the line in both directions, two replies in one read, the output limit" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var err: std.ArrayList(u8) = .empty;
    const what: What = .{ .hook = "emit", .file = "app/Build.roc" };
    // The first reply has the 5 bytes of the request, one of them a newline, and an empty blob.
    const r = try testRunner(a, &err, "read l; printf '{\"blobs\":[5,0]}\\n'; head -c 5; printf '{\"ok\":true}\\n{\"blobs\":[4096]}\\n'; exec sleep 30", 10_000);
    const first = (try r.exchange(a, "{}\n", &.{ "ab\n", "cd" }, .{ .time_ms = 10_000, .out_max = 1024 }, "art", what)).?;
    try std.testing.expectEqualStrings("{\"blobs\":[5,0]}", first.line);
    try std.testing.expectEqual(@as(usize, 2), first.blobs.len);
    try std.testing.expectEqualStrings("ab\ncd", first.blobs[0]);
    try std.testing.expectEqualStrings("{\"ok\":true}", (try r.request("{}\n", "art", what)).?);
    // A length over the limit ends the runner before the bytes come.
    try std.testing.expect(try r.exchange(a, "{}\n", &.{}, .{ .time_ms = 10_000, .out_max = 1024 }, "art", what) == null);
    try std.testing.expect(r.dead);
    try std.testing.expect(std.mem.indexOf(u8, err.items, "the output limit of one request") != null);
}

test "runner errors (P9): a crash reply, an end with no reply, the time limit, a bad reply" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var err: std.ArrayList(u8) = .empty;
    const what: What = .{ .hook = "transform", .file = "app/Post.up", .src = "line one\n" };
    const line = "{\"op\":\"transform\"}\n";
    // A crash reply: told at the file with the crash text; the runner is done.
    {
        const r = try testRunner(a, &err, "read l; echo '{\"ok\":false,\"crash\":\"boom\"}'", 10_000);
        const reply = (try r.request(line, "upper", what)).?;
        try std.testing.expect(try r.failure(reply, "upper", what));
        try std.testing.expect(r.dead);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "── ● PLUGIN CRASH ── app/Post.up:1:1") != null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "The plugin `upper` crashed in `transform`:\n\n    boom") != null);
        r.finish();
    }
    // The runner ends with no reply: a crash, with its exit and its stderr.
    err.clearRetainingCapacity();
    {
        const r = try testRunner(a, &err, "read l; echo 'host: gone' >&2; exit 7", 10_000);
        try std.testing.expect(try r.request(line, "upper", what) == null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "── ● PLUGIN CRASH ── app/Post.up:1:1") != null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "with no reply") != null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "host: gone") != null);
    }
    // No reply within the time limit: a limit; boink stops the runner by its PID.
    err.clearRetainingCapacity();
    {
        const r = try testRunner(a, &err, "read l; exec sleep 30", 300);
        try std.testing.expect(try r.request(line, "upper", what) == null);
        try std.testing.expect(r.dead);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "── ● PLUGIN LIMIT ── app/Post.up:1:1") != null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "within 300 ms") != null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "The plugin `upper` did not answer `transform`") != null);
    }
    // A limit of a request that no plugin owns (`configure` of the runner) names the runner,
    // not an empty plugin (PLN1).
    err.clearRetainingCapacity();
    {
        const r = try testRunner(a, &err, "read l; exec sleep 30", 1);
        try std.testing.expect(try r.request("{\"op\":\"configure\"}\n", "", .{ .hook = "configure", .file = "app/Build.roc", .src = "x\n" }) == null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "── ● PLUGIN LIMIT ── app/Build.roc:1:1") != null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "The plugin runner did not answer `configure` within 1 ms") != null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "``") == null);
    }
    // A memory limit reply, and a reply that is not JSON.
    err.clearRetainingCapacity();
    {
        const r = try testRunner(a, &err, "read l; echo '{\"ok\":false,\"limit\":\"memory\"}'", 10_000);
        try std.testing.expect(try r.failure((try r.request(line, "upper", what)).?, "upper", what));
        try std.testing.expect(std.mem.indexOf(u8, err.items, "reached the memory limit") != null);
    }
    err.clearRetainingCapacity();
    {
        const r = try testRunner(a, &err, "read l; echo 'not json'; exec sleep 30", 10_000);
        try std.testing.expect(try r.failure((try r.request(line, "upper", what)).?, "upper", what));
        try std.testing.expect(r.dead);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "── ● PLUGIN RUNNER ── app/Post.up:1:1") != null);
    }
}

test "rocFiles: the runner's host of this system, not the one of another target" {
    if (roc_targetm.host() == null) return error.SkipZigTest;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const own = roc_targetm.host().?.name;
    const other = if (std.mem.eql(u8, own, "x64win")) "x64mac" else "x64win";
    for ([_][]const u8{ own, other, "wasm32" }) |t| {
        const d = try std.fmt.allocPrint(a, "targets/{s}", .{t});
        try tmp.dir.createDirPath(io, d);
        try tmp.dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(a, "{s}/libhost.a", .{d}), .data = t });
    }
    var out: std.ArrayList([]const u8) = .empty;
    try rocFiles(a, io, try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path}), "", &out);
    var mine: usize = 0;
    for (out.items) |f| {
        try std.testing.expect(std.mem.indexOf(u8, f, other) == null);
        if (std.mem.indexOf(u8, f, own) != null) mine += 1;
    }
    try std.testing.expectEqual(@as(usize, 1), mine);
    try std.testing.expectEqual(@as(usize, 2), out.items.len);
}
