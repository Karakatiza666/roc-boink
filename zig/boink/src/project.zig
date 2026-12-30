//! The `server` and `apps` of `Build.roc` (packages/plugin): their values, and the rules they
//! must hold. runner.zig reads the values from the plugin runner and tells the problems.
//!
//! | Title          | What is wrong |
//! |----------------|---------------|
//! | SERVER FILE    | the server file is not a `.roc` app file of the app directory |
//! | SERVER PATH    | a prefix of `Paths`, or the output of the server program, cannot be used |
//! | PROJECT APP    | an entry of `apps` is not a `.roc` app file of the project |
//! | PROJECT BASE   | the bases of two apps of a project cross |
//! | PROJECT SERVER | an app of a project has a server of its own |

const std = @import("std");
const Io = std.Io;
const pluginm = @import("plugin.zig");

/// The server program of an app.
pub const Server = struct {
    /// The app file, from the app directory.
    file: []const u8,
    /// Null: the server answers every path but those of boink (`answers(All)`). Else only
    /// the paths with one of these prefixes.
    prefixes: ?[]const []const u8 = null,
    env: []const pluginm.EnvVar = &.{},
    /// Where `boink build` writes the program, from the app directory.
    output: []const u8 = "build/server",
};

/// A message (title `SERVER FILE` or `PROJECT APP`) when `file`, a path from `dir`, is not a
/// Roc app file inside `dir` and outside its `.boink`; null when it is one. `what` names the
/// value in the message, and `example` a good path.
pub fn appFileProblem(a: std.mem.Allocator, io: Io, dir: []const u8, file: []const u8, what: []const u8, example: []const u8) !?[]const u8 {
    const why: []const u8 = blk: {
        var stack: pluginm.PathStack = undefined;
        const parts = switch (pluginm.insidePath(file, &stack)) {
            .why => |w| break :blk w,
            .parts => |p| p,
        };
        if (std.mem.eql(u8, parts[0], ".boink")) break :blk "is inside `.boink`, which boink writes";
        if (!std.mem.endsWith(u8, file, ".roc")) break :blk "is not a `.roc` file";
        const src = Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ dir, file }), a, .limited(16 << 20)) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => break :blk "is not a file that boink can read",
        };
        if (!isApp(src)) break :blk "is not a Roc app: it does not start with `app [`";
        return null;
    };
    return try std.fmt.allocPrint(a, "{s} `{s}` {s}. Give the path of a Roc app file inside the directory of this `Build.roc`, such as `{s}`.", .{ what, file, why, example });
}

/// Whether the Roc file `src` has an app header: `app` after the comments.
fn isApp(src: []const u8) bool {
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |l| {
        const code = std.mem.trim(u8, l, " \t\r");
        if (code.len == 0 or code[0] == '#') continue;
        return std.mem.startsWith(u8, code, "app") and (code.len == 3 or code[3] == ' ' or code[3] == '[' or code[3] == '\t');
    }
    return false;
}

/// A message (title `SERVER PATH`) when `prefix` of `answers(Paths(...))` is not a path that
/// the server can answer under the web base `base`; null when it is.
pub fn prefixProblem(a: std.mem.Allocator, prefix: []const u8, base: []const u8) !?[]const u8 {
    const own = try std.fmt.allocPrint(a, "{s}/_boink", .{if (std.mem.eql(u8, base, "/")) "" else base});
    const why: []const u8 = blk: {
        if (prefix.len == 0 or prefix[0] != '/') break :blk "does not start with `/`";
        if (prefix[prefix.len - 1] == '/') break :blk "ends with `/`";
        for ([_][]const u8{ "/__boink", own }) |p| if (std.mem.startsWith(u8, prefix, p))
            break :blk try std.fmt.allocPrint(a, "starts with `{s}`, which boink answers itself", .{p});
        return null;
    };
    return try std.fmt.allocPrint(a, "The prefix `{s}` of `Paths` {s}. Give a path prefix such as `/api`.", .{ prefix, why });
}

/// A message (title `SERVER PATH`) when `boink build` cannot write the server program at
/// `output`; `site` is the path of `Web`. Null when it can.
pub fn outputProblem(a: std.mem.Allocator, output: []const u8, site: []const u8) !?[]const u8 {
    const why: []const u8 = blk: {
        var stack: pluginm.PathStack = undefined;
        const parts = switch (pluginm.insidePath(output, &stack)) {
            .why => |w| break :blk w,
            .parts => |p| p,
        };
        if (pluginm.reservedDir(parts[0])) |r|
            break :blk try std.fmt.allocPrint(a, "is inside `{s}`, which boink uses for something else", .{r});
        var site_stack: pluginm.PathStack = undefined;
        const at_site = switch (pluginm.insidePath(site, &site_stack)) {
            .why => return null,
            .parts => |p| p,
        };
        // One is the other, or is inside it.
        for (0..@min(parts.len, at_site.len)) |k| if (!std.mem.eql(u8, parts[k], at_site[k])) return null;
        break :blk try std.fmt.allocPrint(a, "crosses `{s}`, the output of `Web`", .{site});
    };
    return try std.fmt.allocPrint(a, "The output path `{s}` of `Server` {s}. Give a file name inside the app directory, such as `build/server`.", .{ output, why });
}

/// One app of a project, as its own `Build.roc` gives it.
pub const App = struct {
    /// Its path in `apps`.
    path: []const u8,
    base: []const u8 = "/",
    has_server: bool = false,
};

pub const Problem = struct { title: []const u8, text: []const u8 };

/// The first problem of the apps of a project together (`PROJECT BASE`, `PROJECT SERVER`); null
/// when there is none. Bases are distinct, and no base is inside a base other than `/`.
pub fn appsProblem(a: std.mem.Allocator, apps: []const App) !?Problem {
    for (apps, 0..) |x, k| {
        if (x.has_server) return .{ .title = "PROJECT SERVER", .text = try std.fmt.allocPrint(a, "The app `{s}` has a `server` in its own `Build.roc`. A project has one server: name it in the `Build.roc` of the project.", .{x.path}) };
        for (apps[0..k]) |y| {
            if (std.mem.eql(u8, x.base, y.base)) return .{ .title = "PROJECT BASE", .text = try std.fmt.allocPrint(a, "The apps `{s}` and `{s}` both have the base `{s}`. Give each app its own base with `Web.site(...).base(...)`.", .{ y.path, x.path, x.base }) };
            const outer, const inner = if (x.base.len < y.base.len) .{ x, y } else .{ y, x };
            if (std.mem.eql(u8, outer.base, "/")) continue;
            if (std.mem.startsWith(u8, inner.base, outer.base) and inner.base[outer.base.len] == '/') return .{ .title = "PROJECT BASE", .text = try std.fmt.allocPrint(a, "The base `{s}` of the app `{s}` is inside the base `{s}` of the app `{s}`. Only the app at `/` can have other apps below it.", .{ inner.base, inner.path, outer.base, outer.path }) };
        }
    }
    return null;
}

/// Whether the text of a `Build.roc` gives `apps` a list that is not empty: a line `apps: [x` out of
/// a comment. A quick look, for the commands that find a project in the working directory; the
/// plugin runner gives the list itself.
pub fn namesApps(src: []const u8) bool {
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |l| {
        const code = std.mem.trim(u8, l, " \t\r");
        if (!std.mem.startsWith(u8, code, "apps")) continue;
        const after = std.mem.trimStart(u8, code["apps".len..], " \t");
        if (after.len == 0 or after[0] != ':') continue;
        const value = std.mem.trimStart(u8, after[1..], " \t");
        if (std.mem.startsWith(u8, value, "[]")) continue;
        return true;
    }
    return false;
}

test "project: a server file is a Roc app inside the directory" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.createDirPath(io, "server");
    try tmp.dir.createDirPath(io, ".boink");
    for ([_][2][]const u8{
        .{ "server.roc", "app [main!] {}\n" },
        .{ "server/main.roc", "# The server.\r\n\r\napp [main!] {}\n" },
        .{ ".boink/s.roc", "app [main!] {}\n" },
        .{ "mod.roc", "module [x]\n" },
        .{ "apple.roc", "apple = 1\n" },
        .{ "server.py", "app [main!] {}\n" },
    }) |f| try tmp.dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
    for ([_][]const u8{ "server.roc", "./server.roc", "server/main.roc", "server/../server.roc" }) |good|
        try std.testing.expect(try appFileProblem(a, io, dir, good, "The server file", "server.roc") == null);
    for ([_][2][]const u8{
        .{ "", "is empty" },
        .{ "/abs/s.roc", "is not relative" },
        .{ "../server.roc", "is outside the app directory" },
        .{ ".boink/s.roc", "is inside `.boink`" },
        .{ "server.py", "is not a `.roc` file" },
        .{ "none.roc", "is not a file that boink can read" },
        .{ "mod.roc", "is not a Roc app" },
        .{ "apple.roc", "is not a Roc app" },
    }) |bad| {
        const msg = (try appFileProblem(a, io, dir, bad[0], "The server file", "server.roc")).?;
        try std.testing.expect(std.mem.indexOf(u8, msg, bad[1]) != null);
    }
}

test "project: the prefixes and the output of a server" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "/api", "/api/v1", "/_boink" }) |good| try std.testing.expect(try prefixProblem(a, good, "/docs") == null);
    for ([_][]const u8{ "", "api", "/", "/api/", "/__boink", "/__boink/x", "/_boink", "/_boink/x" }) |bad|
        try std.testing.expect(try prefixProblem(a, bad, "/") != null);
    try std.testing.expect(try prefixProblem(a, "/docs/_boink", "/docs") != null);

    for ([_][]const u8{ "build/server", "server.bin", "distx/server" }) |good| try std.testing.expect(try outputProblem(a, good, "dist") == null);
    try std.testing.expect(try outputProblem(a, "out/server", "out/site") == null);
    for ([_][]const u8{ "", ".", "/abs", "../s", "www/s", "routes/s", ".boink/s", "a/../www/s", "dist", "dist/server", "./dist/server" }) |bad|
        try std.testing.expect(try outputProblem(a, bad, "dist") != null);
    // The site is inside the output.
    try std.testing.expect(try outputProblem(a, "out", "out/site") != null);
}

test "project: the apps of a project together" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const at = struct {
        fn f(path: []const u8, base: []const u8) App {
            return .{ .path = path, .base = base };
        }
    }.f;
    try std.testing.expect(try appsProblem(a, &.{}) == null);
    // `/administrator` is not inside `/admin`.
    try std.testing.expect(try appsProblem(a, &.{ at("a", "/"), at("b", "/admin"), at("c", "/administrator"), at("d", "/docs/v1") }) == null);
    for ([_][2][]const u8{ .{ "/", "/" }, .{ "/admin", "/admin" }, .{ "/admin", "/admin/x" }, .{ "/admin/x", "/admin" } }) |bad| {
        const p = (try appsProblem(a, &.{ at("a", bad[0]), at("b", bad[1]) })).?;
        try std.testing.expectEqualStrings("PROJECT BASE", p.title);
    }
    const p = (try appsProblem(a, &.{ at("a", "/"), .{ .path = "admin/app.roc", .base = "/admin", .has_server = true } })).?;
    try std.testing.expectEqualStrings("PROJECT SERVER", p.title);
    try std.testing.expect(std.mem.indexOf(u8, p.text, "`admin/app.roc`") != null);
}

test "project: namesApps finds a list of apps that is not empty" {
    try std.testing.expect(namesApps("build = Build.{\n\tapps: [\"shop/app.roc\"],\n}\n"));
    try std.testing.expect(namesApps("build = Build.{\n\tapps : [\n\t\t\"a/app.roc\",\n\t],\n}\n"));
    for ([_][]const u8{
        "build = Build.{ web: Web.site(\"dist\") }\n",
        "build = Build.{\n\tapps: [],\n}\n",
        "# apps: [\"a/app.roc\"]\n",
        "\tappsx: [\"a\"]\n",
    }) |src| try std.testing.expect(!namesApps(src));
}
