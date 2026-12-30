//! The bundle of the component files (docs/TEMPLATES_DESIGN.md "JavaScript components"): esbuild puts the
//! packages, the other files and the CSS that they import into files of the site.
//!
//! esbuild is the only program that boink starts for JavaScript. It comes from the `node_modules/` of the
//! app, or from `.boink/node_modules/` when `Build.roc` has the field `npm` (npm.zig). boink runs it with no shell, with fixed arguments and with an
//! environment that has only `NODE_PATH`, and only when its real path is inside the app directory. The only text of the app in the
//! arguments is the path of a component file: `Chart.js` of the app, or a file of a package copy in the app's
//! `.boink/` (jsfile.zig `copyDir`), each after `./` and an output name of letters, digits, `_`, `-` and `/`.
//!
//! | Mode     | esbuild writes                                                                       |
//! |----------|--------------------------------------------------------------------------------------|
//! | `site`   | a file for each component, shared files, CSS, pictures and fonts, all with a hash    |
//! | `dev`    | the same, but the name of a component file has no hash and the text is not minified   |
//! | `single` | one script with all components, `boink_files.Chart()`, and one stylesheet             |
//! | `check`  | nothing that boink uses: its messages count                                          |

const std = @import("std");
const sortm = @import("sort.zig");
const plugin_pathm = @import("plugin_path.zig");
const builtin = @import("builtin");
const diagm = @import("diag.zig");
const jsfilem = @import("jsfile.zig");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const eql = std.mem.eql;

pub const Mode = enum { site, dev, single, check };

pub const In = struct {
    app_dir: []const u8,
    /// The app's file name without `.roc`: the work files are in `.boink/<name>/`.
    name: []const u8,
    /// The component files, from the app directory: `Chart.js`, `.boink/app/pkg/charts/Chart.js`.
    files: []const []const u8,
    /// The effect modules (jsfx.zig), which go to `jsfile.fxDir`. Not in the mode `single`.
    fx: []const Fx = &.{},
    mode: Mode,
    /// The packages are those of `npm` in `Build.roc`.
    npm: bool = false,
};

pub const File = struct { path: []const u8, data: []const u8 };

/// The effect module at `place` of the bundle, made of `file`.
pub const Fx = struct { place: jsfilem.Place, file: []const u8 };

/// What the page loads for one component file.
pub const Entry = struct { js: []const u8, css: ?[]const u8 = null };

pub const Made = struct {
    /// Paths below the directory of the bundle.
    files: []const File = &.{},
    /// One for each of `In.files` and then of `In.fx`, in the same order. Empty in the modes `single` and `check`.
    entries: []const Entry = &.{},
    /// The files of the app that the bundle has, from the app directory. After an error, those
    /// that the messages name.
    sources: []const []const u8 = &.{},
    /// The directories of the packages in the bundle, from the app directory.
    packages: []const []const u8 = &.{},
    messages: []const u8 = "",
    errors: u32 = 0,
};

/// The global name of the script of the mode `single`.
pub const single_name = "boink_files";
pub const single_js = "bundle.js";
pub const single_css = "bundle.css";

/// The directory with the packages of the app. `npm`: those that boink installs.
pub fn packagesDir(a: Allocator, app_dir: []const u8, npm: bool) ![]const u8 {
    return std.fs.path.join(a, &.{ app_dir, if (npm) npm_dir else "node_modules" });
}

const npm_dir = ".boink/node_modules";

const Tool = union(enum) {
    /// The real path of the program.
    ok: []const u8,
    missing,
    /// The package is there, and its program for this system is not.
    no_program,
    /// The package or the program is a link that leaves the app directory.
    outside,
};

/// This system, as the names of packages have it: `linux-x64`.
pub const system = switch (builtin.os.tag) {
    .macos => "darwin",
    .windows => "win32",
    else => |t| @tagName(t),
} ++ "-" ++ switch (builtin.cpu.arch) {
    .x86_64 => "x64",
    .aarch64 => "arm64",
    else => |t| @tagName(t),
};
const program = "@esbuild/" ++ system ++ if (builtin.os.tag == .windows) "/esbuild.exe" else "/bin/esbuild";

/// The program itself and not the script in `node_modules/.bin/`, which needs Node.
fn findTool(a: Allocator, io: Io, app_dir: []const u8, npm: bool) !Tool {
    const app = try realPath(a, io, app_dir) orelse return .missing;
    const package = try realPath(a, io, try std.fs.path.join(a, &.{ try packagesDir(a, app_dir, npm), "esbuild" })) orelse return .missing;
    if (!isInside(package, app)) return .outside;
    // pnpm puts the packages that esbuild needs beside its real directory.
    for ([_][]const u8{ std.fs.path.dirname(package).?, try std.fs.path.join(a, &.{ package, "node_modules" }) }) |dir| {
        const path = try realPath(a, io, try std.fs.path.join(a, &.{ dir, program })) orelse continue;
        return if (isInside(path, app)) .{ .ok = path } else .outside;
    }
    return .no_program;
}

/// Whether the app has esbuild. `boink check` bundles only then.
pub fn hasTool(a: Allocator, io: Io, app_dir: []const u8, npm: bool) !bool {
    return try findTool(a, io, app_dir, npm) == .ok;
}

fn realPath(a: Allocator, io: Io, path: []const u8) !?[]const u8 {
    return Io.Dir.cwd().realPathFileAlloc(io, path, a) catch |e| switch (e) {
        error.OutOfMemory => return e,
        else => return null,
    };
}

fn isInside(path: []const u8, dir: []const u8) bool {
    return path.len > dir.len + 1 and std.mem.startsWith(u8, path, dir) and std.fs.path.isSep(path[dir.len]);
}

/// The file types that a package or a stylesheet names by their URL.
const url_types = [_][]const u8{ ".woff2", ".woff", ".ttf", ".otf", ".eot", ".svg", ".png", ".jpg", ".jpeg", ".gif", ".webp", ".avif" };

/// Run esbuild on `in.files`, which are in the app directory.
pub fn run(a: Allocator, io: Io, in: In) !Made {
    var said: Said = .{ .a = a, .io = io, .app_dir = in.app_dir, .npm = in.npm };
    // The file that a message with no place in one is about.
    const first = if (in.files.len > 0) in.files[0] else in.fx[0].file;
    const tool = switch (try findTool(a, io, in.app_dir, in.npm)) {
        .ok => |path| path,
        else => |fault| {
            try said.noTool(first, fault);
            return said.made();
        },
    };

    // esbuild runs in the app directory, so its paths and those of its messages start there.
    const out_dir = try cat(a, &.{ ".boink/", in.name, "/bundle-", @tagName(in.mode) });
    const out_path = try std.fs.path.join(a, &.{ in.app_dir, out_dir });
    const cwd = Io.Dir.cwd();
    try cwd.deleteTree(io, out_path);
    try cwd.createDirPath(io, out_path);
    defer cwd.deleteTree(io, out_path) catch {};
    const meta = "meta.json";

    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(a, &.{ tool, "--bundle", "--log-level=error", "--log-limit=10", "--color=false", try cat(a, &.{ "--metafile=", out_dir, "/" ++ meta }) });
    for (url_types) |ext| try argv.append(a, try cat(a, &.{ "--loader:", ext, if (in.mode == .single) "=dataurl" else "=file" }));
    if (in.mode == .single) {
        const entry = "entry.js";
        try cwd.writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ out_path, entry }), .data = try singleEntry(a, in.files) });
        try argv.appendSlice(a, &.{ "--format=iife", "--global-name=" ++ single_name, "--minify", try cat(a, &.{ "--outfile=", out_dir, "/" ++ single_js }), try cat(a, &.{ "./", out_dir, "/" ++ entry }) });
    } else {
        try argv.appendSlice(a, &.{ "--format=esm", "--splitting", "--chunk-names=[name].[hash]", "--asset-names=[name].[hash]", try cat(a, &.{ "--outdir=", out_dir }) });
        // `[dir]` is the directory of the output name (`out=in`): a package's file in `boink dev`,
        // and of an effect module. `--outbase` keeps it when all entries are in one directory.
        try argv.append(a, "--outbase=.");
        try argv.appendSlice(a, if (in.mode == .dev) &.{"--entry-names=[dir]/[name]"} else &.{ "--entry-names=[dir]/[name].[hash]", "--minify" });
        for (in.files) |f| try argv.append(a, try cat(a, &.{ try entryStem(a, f, in.mode), "=./", f }));
        const dev = in.mode == .dev;
        for (in.fx) |f| {
            const stem = if (dev) try jsfilem.devStem(a, f.place) else try jsfilem.siteStem(a, f.place);
            try argv.append(a, try cat(a, &.{ jsfilem.fxDir(dev), "/", stem, "=./", f.file }));
        }
    }

    var env: std.process.Environ.Map = .init(a);
    if (builtin.os.tag == .windows) try env.put("SystemRoot", "C:\\Windows");
    // The rules of Node do not find this directory from the files of the app.
    if (in.npm) try env.put("NODE_PATH", try std.fs.path.resolveAlloc(a, &.{ try std.process.currentPathAlloc(io, a), try packagesDir(a, in.app_dir, true) }));
    const ran = std.process.run(a, io, .{
        .argv = argv.items,
        .cwd = .{ .path = in.app_dir },
        .environ_map = &env,
        .timeout = .{ .duration = .{ .raw = .fromSeconds(60), .clock = .awake } },
    }) catch |e| switch (e) {
        error.OutOfMemory => return e,
        else => {
            try said.fail(first, "JS BUNDLE", &.{ "esbuild (`", tool, "`) did not run: ", @errorName(e), "." });
            return said.made();
        },
    };
    if (ran.term != .exited or ran.term.exited != 0) {
        try said.tell(first, ran.stderr);
        return said.made();
    }
    if (in.mode == .check) return .{};
    const meta_text = try cwd.readFileAlloc(io, try std.fs.path.join(a, &.{ out_path, meta }), a, .limited(64 << 20));
    return read(a, io, in, out_dir, meta_text);
}

/// The script of `single`: `boink_files.Chart()` runs `Chart.js` at its first call.
fn singleEntry(a: Allocator, files: []const []const u8) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    for (files) |f| try o.appendSlice(a, try cat(a, &.{ "export const ", try singleId(a, f), " = () => import('../../../", f, "');\n" }));
    return o.items;
}

/// The place of the component file `file` (`In.files`).
fn placeOf(a: Allocator, file: []const u8) !jsfilem.Place {
    return try jsfilem.placeOf(a, file) orelse .{ .key = "", .name = std.fs.path.stem(file) };
}

/// The output name of the component file `file` without the extension: in `boink dev` its path below
/// `_boink/js/`, else its name in the site before the hash (jsfile.zig).
fn entryStem(a: Allocator, file: []const u8, mode: Mode) ![]const u8 {
    const place = try placeOf(a, file);
    return if (mode == .dev) jsfilem.devStem(a, place) else jsfilem.siteStem(a, place);
}

/// The name of the component file `file` in the script of `single`: `Chart`, `charts$Chart`.
pub fn singleId(a: Allocator, file: []const u8) ![]const u8 {
    const id = try a.dupe(u8, try jsfilem.siteStem(a, try placeOf(a, file)));
    std.mem.replaceScalar(u8, id, '-', '$');
    return id;
}

pub fn cat(a: Allocator, parts: []const []const u8) ![]const u8 {
    return std.mem.concat(a, u8, parts);
}

// ---- what esbuild made ----

/// The parts of esbuild's metafile that boink reads:
/// `{ outputs: { <file>: { entryPoint, cssBundle, inputs: { <file>: { bytesInOutput } } } } }`.
fn read(a: Allocator, io: Io, in: In, out_dir: []const u8, meta_text: []const u8) !Made {
    const meta = try std.json.parseFromSliceLeaky(std.json.Value, a, meta_text, .{});
    const outputs = fieldOf(meta, "outputs") orelse return error.BadMetafile;
    var files: std.ArrayList(File) = .empty;
    var sources: Names = .{};
    var packages: Names = .{};
    const entries = try a.alloc(Entry, if (in.mode == .single) 0 else in.files.len + in.fx.len);
    const entry_inputs = try a.alloc([]const u8, entries.len);
    for (entry_inputs, 0..) |*f, k| f.* = if (k < in.files.len) in.files[k] else in.fx[k - in.files.len].file;
    for (outputs.object.keys(), outputs.object.values()) |path, out| {
        const data = try Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ in.app_dir, path }), a, .limited(256 << 20));
        const name = path[out_dir.len + 1 ..];
        try files.append(a, .{ .path = name, .data = data });
        if (textOf(out, "entryPoint")) |point| for (entry_inputs, entries) |f, *e| if (eql(u8, f, point)) {
            e.* = .{ .js = name, .css = if (textOf(out, "cssBundle")) |css| css[out_dir.len + 1 ..] else null };
        };
        const inputs = fieldOf(out, "inputs") orelse continue;
        for (inputs.object.keys(), inputs.object.values()) |file, part| {
            if (plugin_pathm.packageOf(file)) |dir| {
                if (in.npm and !std.mem.startsWith(u8, dir, npm_dir)) {
                    var said: Said = .{ .a = a, .io = io, .app_dir = in.app_dir };
                    try said.fail(if (in.files.len > 0) in.files[0] else in.fx[0].file, "JS IMPORT", &.{ "esbuild takes a package from `", dir, "` and not from `npm` in `Build.roc`, because that directory is above the app. Remove the package there." });
                    return said.made();
                }
                // A package that the bundle has no text of needs no licence.
                if (fieldOf(part, "bytesInOutput")) |n| if (n.integer > 0) try packages.add(a, dir);
            } else if (!std.mem.startsWith(u8, file, ".boink/")) try sources.add(a, file);
        }
    }
    return .{ .files = files.items, .entries = entries, .sources = sources.sorted(), .packages = packages.sorted() };
}

pub fn fieldOf(v: std.json.Value, name: []const u8) ?std.json.Value {
    return if (v == .object) v.object.get(name) else null;
}

pub fn textOf(v: std.json.Value, name: []const u8) ?[]const u8 {
    const x = fieldOf(v, name) orelse return null;
    return if (x == .string) x.string else null;
}

pub const Names = struct {
    list: std.ArrayList([]const u8) = .empty,

    pub fn add(n: *Names, a: Allocator, name: []const u8) !void {
        for (n.list.items) |x| if (eql(u8, x, name)) return;
        try n.list.append(a, name);
    }

    pub fn sorted(n: *Names) []const []const u8 {
        sortm.texts(n.list.items);
        return n.list.items;
    }
};

// ---- the licences ----

pub const Licenses = struct {
    /// The text of `npm-licenses.txt`.
    text: []const u8,
    /// The warnings NPM LICENSE.
    messages: []const u8,
};

/// The licences of `packages` (`Made.packages`, and those of the files that the app names, pkgfile.zig).
/// boink reads `package.json` and the licence files at the top of each package.
pub fn licenses(a: Allocator, io: Io, app_dir: []const u8, packages: []const []const u8) !Licenses {
    var o: std.ArrayList(u8) = .empty;
    var said: Said = .{ .a = a, .io = io, .app_dir = app_dir };
    for (packages) |path| {
        const dir_path = try std.fs.path.join(a, &.{ app_dir, path });
        const about = try aboutPackage(a, io, dir_path);
        if (o.items.len > 0) try o.appendSlice(a, "\n----------------------------------------\n\n");
        const title = try cat(a, &.{ about.name orelse path, " ", about.version });
        try o.appendSlice(a, try cat(a, &.{ title, "\nLicense: ", about.license, "\n" }));
        var dir = Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch continue;
        defer dir.close(io);
        var names: Names = .{};
        var it = dir.iterate();
        while (try it.next(io)) |e| if (isLicenseFile(e.name)) try names.add(a, try a.dupe(u8, e.name));
        for (names.sorted()) |name| {
            const text = dir.readFileAlloc(io, name, a, .limited(4 << 20)) catch continue;
            try o.appendSlice(a, try cat(a, &.{ "\n", std.mem.trimEnd(u8, text, "\r\n"), "\n" }));
        }
        if (names.list.items.len == 0) try said.warn(try cat(a, &.{ path, "/package.json" }), "NPM LICENSE", &.{ title, " has no licence file, and the licence in its package.json is: ", about.license, ". Find out what you must publish with the site." });
    }
    return .{ .text = o.items, .messages = said.out.items };
}

fn isLicenseFile(name: []const u8) bool {
    for ([_][]const u8{ "LICENSE", "LICENCE", "COPYING", "NOTICE" }) |start| if (std.ascii.startsWithIgnoreCase(name, start)) return true;
    return false;
}

pub const About = struct { name: ?[]const u8 = null, version: []const u8 = "", license: []const u8 = "not given" };

pub fn aboutPackage(a: Allocator, io: Io, dir: []const u8) !About {
    var about: About = .{};
    const text = Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ dir, "package.json" }), a, .limited(16 << 20)) catch return about;
    const v = std.json.parseFromSliceLeaky(std.json.Value, a, text, .{}) catch return about;
    if (textOf(v, "name")) |x| about.name = x;
    if (textOf(v, "version")) |x| about.version = x;
    // Old packages write `{ "type": "MIT", "url": ... }`.
    const license = fieldOf(v, "license") orelse return about;
    if (textOf(v, "license") orelse textOf(license, "type")) |x| about.license = x;
    return about;
}

// ---- the messages ----

/// The message about the package `name`, which is not in the packages of the app (`packagesDir`).
pub fn notInstalled(a: Allocator, io: Io, app_dir: []const u8, name: []const u8, npm: bool) ![]const u8 {
    var said: Said = .{ .a = a, .io = io, .app_dir = app_dir, .npm = npm };
    return cat(a, &.{ "The package `", name, "` is not installed. ", try said.remedy(name, false) });
}

pub const Said = struct {
    a: Allocator,
    io: Io,
    app_dir: []const u8,
    npm: bool = false,
    out: std.ArrayList(u8) = .empty,
    sources: Names = .{},
    errors: u32 = 0,

    fn made(s: *Said) Made {
        return .{ .messages = s.out.items, .errors = s.errors, .sources = s.sources.sorted() };
    }

    fn noTool(s: *Said, file: []const u8, fault: Tool) !void {
        return switch (fault) {
            .ok => unreachable,
            .missing => s.fail(file, "NPM TOOL", &.{ "A component file of this app has an `import` or is TypeScript, so boink bundles these files with esbuild, and the app has no esbuild. ", try s.remedy("esbuild", true) }),
            .no_program => s.fail(file, "NPM TOOL", &.{ "`", if (s.npm) npm_dir else "node_modules", "/esbuild` has no program for this system (`" ++ program ++ "`). Install the packages again on this system, with the optional ones: `", try s.installAll(), "`." }),
            .outside => s.fail(file, "NPM TOOL", &.{ "The esbuild in `node_modules/` is a link that leaves the directory of the app, and boink starts only a program inside it. ", try s.remedy("esbuild", true) }),
        };
    }

    fn fail(s: *Said, file: []const u8, title: []const u8, text: []const []const u8) !void {
        return s.failAt(.{ .file = file }, title, text);
    }

    fn failAt(s: *Said, at: Place, title: []const u8, text: []const []const u8) !void {
        const src = Io.Dir.cwd().readFileAlloc(s.io, try std.fs.path.join(s.a, &.{ s.app_dir, at.file }), s.a, .limited(16 << 20)) catch "";
        try s.failSrc(at.file, src, diagm.posOf(src, at.line, at.col), title, text);
        // A package copy is boink's, and no file of the app.
        if (plugin_pathm.packageOf(at.file) == null and !std.mem.startsWith(u8, at.file, ".boink/")) try s.sources.add(s.a, at.file);
    }

    /// An error at the byte `pos` of `src`, the text of `file`.
    pub fn failSrc(s: *Said, file: []const u8, src: []const u8, pos: usize, title: []const u8, text: []const []const u8) !void {
        var d: diagm.Diag = .{ .gpa = s.a, .file = file, .src = src };
        if (d.report(pos, title, "{s}", .{try cat(s.a, text)}) == error.OutOfMemory) return error.OutOfMemory;
        try s.out.appendSlice(s.a, d.out.items);
        s.errors += 1;
    }

    pub fn warn(s: *Said, file: []const u8, title: []const u8, text: []const []const u8) !void {
        var d: diagm.Diag = .{ .gpa = s.a, .file = file, .src = "" };
        try d.warn(0, title, "{s}", .{try cat(s.a, text)});
        try s.out.appendSlice(s.a, d.out.items);
    }

    /// The package manager of the app, by its lock file.
    fn manager(s: *Said) !enum { npm, pnpm, yarn, bun } {
        if (try s.has("pnpm-lock.yaml")) return .pnpm;
        if (try s.has("yarn.lock")) return .yarn;
        if (try s.has("bun.lock") or try s.has("bun.lockb")) return .bun;
        return .npm;
    }

    fn has(s: *Said, name: []const u8) !bool {
        const path = try std.fs.path.join(s.a, &.{ s.app_dir, name });
        Io.Dir.cwd().access(s.io, path, .{}) catch return false;
        return true;
    }

    /// How the package `name` gets into the app.
    fn remedy(s: *Said, name: []const u8, tool: bool) ![]const u8 {
        if (s.npm) return if (tool) "Run `boink check`, which installs it." else "Add it to `npm` in `Build.roc`.";
        return cat(s.a, &.{ "Run `", try s.install(name, tool), "` in the directory of the app." });
    }

    /// The command that adds the package `name` to the app. When `package.json` has it, only the
    /// install is missing.
    fn install(s: *Said, name: []const u8, tool: bool) ![]const u8 {
        const text = Io.Dir.cwd().readFileAlloc(s.io, try std.fs.path.join(s.a, &.{ s.app_dir, "package.json" }), s.a, .limited(16 << 20)) catch "";
        if (std.mem.indexOf(u8, text, try cat(s.a, &.{ "\"", name, "\"" })) != null) return s.installAll();
        const m = try s.manager();
        const add = if (m == .npm) " install" else " add";
        const dev = if (m == .yarn or m == .bun) " --dev " else " --save-dev ";
        return cat(s.a, &.{ @tagName(m), add, if (tool) dev else " ", name });
    }

    fn installAll(s: *Said) ![]const u8 {
        if (s.npm) return "boink check";
        return cat(s.a, &.{ @tagName(try s.manager()), " install" });
    }

    /// The errors of esbuild (`stderr`) as messages of boink:
    ///
    ///     ✘ [ERROR] Could not resolve "uplot"
    ///
    ///         Chart.js:1:18:
    ///           1 │ import uPlot from 'uplot';
    fn tell(s: *Said, file: []const u8, stderr: []const u8) !void {
        const head = "[ERROR] ";
        var at = std.mem.indexOf(u8, stderr, head);
        while (at) |start| {
            const next = std.mem.indexOfPos(u8, stderr, start + 1, head);
            const block = stderr[start + head.len .. next orelse stderr.len];
            const text = block[0 .. std.mem.indexOfScalar(u8, block, '\n') orelse block.len];
            const place: Place = placeIn(block) orelse .{ .file = file };
            const quoted = "Could not resolve \"";
            if (std.mem.startsWith(u8, text, quoted) and std.mem.endsWith(u8, text, "\"")) {
                try s.unresolved(place, text[quoted.len .. text.len - 1], block);
            } else try s.failAt(place, "JS BUNDLE", &.{ "esbuild: ", text });
            at = next;
        }
        if (s.errors == 0) try s.fail(file, "JS BUNDLE", &.{ "esbuild failed: ", std.mem.trim(u8, stderr, " \r\n") });
    }

    fn unresolved(s: *Said, at: Place, path: []const u8, block: []const u8) !void {
        const name = plugin_pathm.packageName(path);
        const is_file = path.len == 0 or path[0] == '.' or path[0] == '/';
        const text: []const []const u8 = if (is_file)
            &.{ "There is no file `", path, "`." }
        else if (std.mem.indexOf(u8, block, "is built into node") != null)
            &.{ "`", path, "` is a module of Node.js, and a browser does not have it." }
        else if (try realPath(s.a, s.io, try std.fs.path.join(s.a, &.{ try packagesDir(s.a, s.app_dir, s.npm), name })) != null)
            &.{ "The package `", name, "` is installed, and it has no `", path, "` that a file can import." }
        else if (try packageOfCopy(s.a, at.file)) |p|
            return s.failAt(at, "NPM DEP", try s.packageDep(p, std.fs.path.basename(at.file), name))
        else
            &.{ "The package `", name, "` is not installed. ", try s.remedy(name, false) };
        return s.failAt(at, "JS IMPORT", text);
    }

    /// NPM DEP: the JS file `file` of the Boink package `p.key` imports the npm package `name`, which
    /// the app did not install. The app installs the npm packages of its Boink packages.
    fn packageDep(s: *Said, p: jsfilem.Place, file: []const u8, name: []const u8) ![]const []const u8 {
        const said = try cat(s.a, &.{ "`", file, "` of the package `", p.key, "` imports `", name, "`. " });
        if (s.npm) return s.a.dupe([]const u8, &.{ said, "Add it to `npm` in Build.roc: `{ name: \"", name, "\", version: \"...\" }`." });
        return s.a.dupe([]const u8, &.{ said, "Install it in the app: ", try s.remedy(name, false) });
    }
};

/// The Boink package whose copy holds `file` (from the app directory); null for a file of the app.
fn packageOfCopy(a: Allocator, file: []const u8) !?jsfilem.Place {
    const p = try jsfilem.placeOf(a, file) orelse return null;
    return if (p.key.len > 0) p else null;
}

/// A place in a file of the app; `col` counts from 1.
const Place = struct { file: []const u8, line: u32 = 1, col: u32 = 1 };

/// The line `    Chart.js:1:18:` of an error.
fn placeIn(block: []const u8) ?Place {
    var lines = std.mem.splitScalar(u8, block, '\n');
    _ = lines.first();
    while (lines.next()) |l| {
        const t = std.mem.trim(u8, l, " \r");
        if (t.len == 0) continue;
        if (t[t.len - 1] != ':') return null;
        var parts = std.mem.splitBackwardsScalar(u8, t[0 .. t.len - 1], ':');
        const col = std.fmt.parseInt(u32, parts.first(), 10) catch return null;
        const line = std.fmt.parseInt(u32, parts.next() orelse return null, 10) catch return null;
        return .{ .file = parts.rest(), .line = line, .col = col + 1 };
    }
    return null;
}

test "isInside: a directory with the same start of its name is outside" {
    try std.testing.expect(isInside("/app/node_modules/x", "/app"));
    for ([_][]const u8{ "/app", "/app/", "/app2/x", "/other/app/x" }) |path| try std.testing.expect(!isInside(path, "/app"));
}

test "placeIn: the place of an error, also with a colon in the path, and none" {
    const at = placeIn("Could not resolve \"x\"\r\n\r\n    lib/a.js:12:0:\r\n      12 | x").?;
    try std.testing.expectEqualStrings("lib/a.js", at.file);
    try std.testing.expectEqual(@as(u32, 12), at.line);
    try std.testing.expectEqual(@as(u32, 1), at.col);
    try std.testing.expectEqualStrings("C:/a.js", placeIn("no\n\n  C:/a.js:1:2:\n").?.file);
    for ([_][]const u8{ "no", "no\n\n", "no\n\n  a note\n", "no\n\n  a.js:x:1:\n", "no\n\n  a.js:\n" }) |block| try std.testing.expect(placeIn(block) == null);
}

test "isLicenseFile" {
    for ([_][]const u8{ "LICENSE", "license.md", "LICENCE.txt", "COPYING", "NOTICE", "LICENSE-MIT" }) |name| try std.testing.expect(isLicenseFile(name));
    for ([_][]const u8{ "package.json", "README.md", "my-license" }) |name| try std.testing.expect(!isLicenseFile(name));
}
